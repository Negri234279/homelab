# Orden de arranque del homelab

Guía paso a paso para levantar el cluster desde cero, tanto en modo **GitOps (Flux)** como en modo **manual** (útil para debugging o primeras pruebas).

---

## Prerequisitos

| Requisito | Verificación |
|---|---|
| RPi5 accesible por SSH | `ssh negri@192.168.1.7` |
| Clave SSH de `negri` autorizada en RPi5 | `ssh-copy-id negri@192.168.1.7` |
| Ansible instalado en tu máquina | `ansible --version` |
| kubectl instalado en tu máquina | `kubectl version --client` |
| flux CLI instalado | `flux --version` |
| age instalado (para SOPS) | `age --version` |
| Token Cloudflare con permiso `Zone:DNS:Edit` para `negri.es` | Panel Cloudflare → API Tokens |
| Cuenta GitHub con acceso al repo | `gh auth status` |
| Vault de Ansible preparado y cifrado | Ver pasos a continuación |

---

## Fase 0 — Preparacion del vault SSH (3 pasos manuales)

Antes de ejecutar cualquier playbook hay que preparar el vault con la clave publica del usuario `negri-remote` (unico usuario con acceso SSH desde el exterior).

```bash
# Paso 1 — Generar par de claves ED25519 dedicado para el acceso remoto
ssh-keygen -t ed25519 -C "negri-remote@rpi5" -f ~/.ssh/negri-remote_ed25519
#   ~/.ssh/negri-remote_ed25519      → clave privada (NUNCA en el repo)
#   ~/.ssh/negri-remote_ed25519.pub  → clave publica (va al vault)

# Paso 2 — Pegar la clave publica en el vault
# Edita ansible/inventory/group_vars/k3s_server/vault.yml
# Sustituye el placeholder por la clave publica real:
cat ~/.ssh/negri-remote_ed25519.pub
# Ejemplo del contenido esperado en vault.yml:
#   remote_access_user_ssh_pubkey: "ssh-ed25519 AAAA... negri-remote@rpi5"

# Paso 3 — Cifrar el vault
ansible-vault encrypt ansible/inventory/group_vars/k3s_server/vault.yml
# Introduce una contrasena segura y guardala en tu gestor de contrasenas
```

> Estos pasos solo son necesarios la **primera vez** o si rotas las claves de `negri-remote`.
> Ver [credentials-management.md](credentials-management.md) para mas detalles de Ansible Vault.

---

## Fase 1 — Provisioning del nodo (Ansible)

Prepara el RPi5: instala k3s, aplica hardening SSH/firewall, configura kernel y crea el usuario de acceso remoto.

```bash
# Desde la raíz del repo
cd /ruta/a/homelab

# 1. Instalar colecciones Ansible
ansible-galaxy collection install -r ansible/requirements.yml

# 2. Verificar conectividad
ansible k3s_server -i ansible/inventory/hosts.yml -m ansible.builtin.ping

# 3. Dry-run (sin cambios reales)
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml \
  --ask-vault-pass \
  --check --diff

# 4. Ejecutar provisioning completo
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml \
  --ask-vault-pass

# 5. Verificar que k3s está activo
ssh negri@192.168.1.7 "sudo k3s kubectl get nodes"
```

**Resultado esperado:**
```
NAME   STATUS   ROLES                  AGE   VERSION
rpi5   Ready    control-plane,master   1m    v1.35.1+k3s1
```

El kubeconfig se copia automáticamente a `~/.kube/config` con la IP `192.168.1.7`.

```bash
# Verificar acceso local
kubectl get nodes
```

---

## Fase 2 — Secrets (SOPS + age)

Cifra el API token de Cloudflare antes de hacer cualquier commit.

```bash
# 1. Generar clave age (solo la primera vez)
mkdir -p ~/.config/sops/age
age-keygen -o ~/.config/sops/age/keys.txt

# La clave pública aparece en el output, p.ej.:
#   Public key: age1xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx

# 2. Actualiza .sops.yaml en la raíz del repo con tu clave pública
#    Edita el campo: age: "age1xxx..."

# 3. Rellena el token de Cloudflare en el secret (en claro, aún NO en git)
#    Edita: kubernetes/infrastructure/configs/cert-manager/cloudflare-secret.yaml
#    Campo: api-token: "tu-token-cloudflare"

# 4. Cifra el archivo
export SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt
sops --encrypt --in-place \
  kubernetes/infrastructure/configs/cert-manager/cloudflare-secret.yaml

# 5. Verifica que está cifrado (debe mostrar sops metadata, no el token en claro)
head -20 kubernetes/infrastructure/configs/cert-manager/cloudflare-secret.yaml
```

---

## Fase 3 — Bootstrap de Flux CD

Flux se instala en el cluster y conecta el repo de GitHub como fuente de verdad.

```bash
# 1. Exporta tu GitHub token
export GITHUB_TOKEN=ghp_xxxxxxxxxxxx

# 2. Bootstrap (crea flux-system en el cluster y hace commit de gotk-components.yaml)
flux bootstrap github \
  --owner=TU_USUARIO_GITHUB \
  --repository=homelab \
  --branch=main \
  --path=kubernetes/flux-system \
  --personal

# El bootstrap sobreescribirá kubernetes/flux-system/kustomization.yaml.
# Asegúrate de que incluye las entradas adicionales:

# 3. Verifica/edita kubernetes/flux-system/kustomization.yaml para que tenga:
#
#   resources:
#     - gotk-components.yaml
#     - gotk-sync.yaml
#     - infrastructure-controllers.yaml   ← añadir si bootstrap los eliminó
#     - infrastructure-configs.yaml       ← añadir si bootstrap los eliminó
#     - apps.yaml                         ← añadir si bootstrap los eliminó
#
# Si bootstrap los eliminó, recupéralos con git y haz commit+push.

# 4. Crea el secret de SOPS en el cluster para que Flux pueda descifrar
kubectl create secret generic sops-age \
  --namespace=flux-system \
  --from-file=age.agekey=$HOME/.config/sops/age/keys.txt

# 5. Verifica estado de Flux
flux check
flux get all -A
```

---

## Fase 4 — Infraestructura base (cert-manager + Traefik)

Flux aplica la infraestructura automáticamente gracias al pipeline de Kustomizations.
El orden garantizado por `dependsOn` es:

```
infrastructure-controllers  →  infrastructure-configs  →  apps
       (HelmReleases)              (ClusterIssuers,            (tus apps)
                                    Middlewares, Certs)
```

Puedes seguir el progreso en tiempo real:

```bash
# Ver estado de las Kustomizations
watch flux get kustomizations

# Ver HelmReleases
watch kubectl get helmreleases -A

# Logs de cert-manager
kubectl logs -n cert-manager deploy/cert-manager -f

# Logs de Traefik
kubectl logs -n traefik deploy/traefik -f
```

**Resultado esperado (5-10 min tras el bootstrap):**

```
NAME                        READY   STATUS
infrastructure-controllers  True    Applied revision: main/xxxx
infrastructure-configs       True    Applied revision: main/xxxx
apps                         True    Applied revision: main/xxxx
```

```bash
# Verificar cert-manager
kubectl get pods -n cert-manager

# Verificar Traefik
kubectl get pods -n traefik
kubectl get svc -n traefik   # debe mostrar EXTERNAL-IP: 192.168.1.7
```

---

## Fase 5 — Certificado wildcard (staging → prod)

### 5a. Verificar con staging primero

El wildcard certificate apunta a `letsencrypt-staging` por defecto.

```bash
# Observar el proceso de emisión
kubectl get certificate -n traefik -w
kubectl describe certificate wildcard-negri-es -n traefik

# Ver los challenges DNS-01
kubectl get challenges -A
kubectl describe challenge -A
```

Un challenge exitoso actualiza el registro TXT `_acme-challenge.negri.es` en Cloudflare y lo verifica Let's Encrypt. Tarda 1-3 minutos.

**Estado esperado:**
```
NAME                READY   SECRET                  AGE
wildcard-negri-es   True    wildcard-negri-es-tls   3m
```

### 5b. Promover a producción

Cuando staging funcione:

```bash
# Edita el issuerRef en el Certificate
# kubernetes/infrastructure/configs/cert-manager/wildcard-certificate.yaml
#   issuerRef:
#     name: letsencrypt-prod   ← cambiar de letsencrypt-staging

# Aplica el cambio (Flux lo reconciliará automáticamente tras el commit)
git add kubernetes/infrastructure/configs/cert-manager/wildcard-certificate.yaml
git commit -m "feat: promote wildcard cert to letsencrypt-prod"
git push

# Forzar reconciliación inmediata si no quieres esperar el interval
flux reconcile kustomization infrastructure-configs --with-source

# Seguir la emisión
kubectl get certificate -n traefik -w
```

---

## Aplicación manual (sin Flux)

Útil para debugging o cuando Flux no está disponible.

```bash
# Orden obligatorio — respetar dependencias de CRDs

# 1. cert-manager (instala los CRDs primero)
kubectl apply -k kubernetes/infrastructure/controllers/cert-manager/
kubectl wait --for=condition=Available deploy/cert-manager \
  -n cert-manager --timeout=120s

# 2. Traefik
kubectl apply -k kubernetes/infrastructure/controllers/traefik/
kubectl wait --for=condition=Available deploy/traefik \
  -n traefik --timeout=120s

# 3. Secret de Cloudflare (descifrar con SOPS antes)
sops --decrypt kubernetes/infrastructure/configs/cert-manager/cloudflare-secret.yaml \
  | kubectl apply -f -

# 4. ClusterIssuers + Certificate + Middlewares
kubectl apply -k kubernetes/infrastructure/configs/cert-manager/
kubectl apply -k kubernetes/infrastructure/configs/traefik/

# 5. Apps
kubectl apply -k kubernetes/apps/
```

---

## Comandos de diagnóstico frecuentes

```bash
# ── Flux ─────────────────────────────────────────────────────────────────────
flux check                                     # salud del sistema Flux
flux get all -A                                # estado de todos los recursos Flux
flux reconcile source git flux-system          # forzar pull del repo
flux reconcile kustomization infrastructure-controllers --with-source

# ── cert-manager ─────────────────────────────────────────────────────────────
kubectl get clusterissuers                     # estado de los issuers
kubectl get certificates -A                    # estado de todos los certs
kubectl get certificaterequests -A             # peticiones en curso
kubectl get orders -A                          # órdenes ACME
kubectl get challenges -A                      # challenges DNS-01 activos
kubectl describe certificate wildcard-negri-es -n traefik

# ── Traefik ───────────────────────────────────────────────────────────────────
kubectl get ingressroutes -A                   # rutas configuradas
kubectl get middlewares -A                     # middlewares disponibles
kubectl get tlsstores -A                       # TLS stores
kubectl get svc traefik -n traefik             # verificar ExternalIP
kubectl logs deploy/traefik -n traefik --tail=50 -f

# ── k3s ───────────────────────────────────────────────────────────────────────
kubectl get nodes -o wide
kubectl top nodes                              # uso de CPU/RAM (requiere metrics-server)
kubectl get pods -A | grep -v Running          # pods que no están Running
```

---

## Resumen visual del flujo

```
[ Tu máquina ]
      │
      │  ansible-playbook site.yml
      ▼
[ RPi5 192.168.1.7 ]
  k3s server activo
      │
      │  flux bootstrap github
      ▼
[ Flux en k3s ]
  GitRepository → github.com/TU_USUARIO/homelab
      │
      ├─▶ infrastructure-controllers
      │       cert-manager  (HelmRelease)
      │       traefik       (HelmRelease)
      │           │  wait: true
      ├─▶ infrastructure-configs  (dependsOn: controllers)
      │       ClusterIssuer staging + prod
      │       Certificate *.negri.es  ──▶ Cloudflare DNS-01 ──▶ Let's Encrypt
      │       TLSStore default
      │       Middlewares (local-only, security-headers, cloudflare-real-ip)
      │
      └─▶ apps  (dependsOn: configs)
              tus apps con IngressRoute + TLS automático
```

---

## Troubleshooting rápido

| Síntoma | Causa probable | Solución |
|---|---|---|
| Certificate en estado `False` | Token Cloudflare incorrecto o permisos | Verificar secret y recrear ClusterIssuer |
| Challenge pendiente >5 min | Registro TXT no propagado | `kubectl describe challenge -A` → ver logs |
| Traefik sin ExternalIP | servicelb deshabilitado y no hay externalIPs | Verificar `helm values` → `service.spec.externalIPs` |
| 403 en app local | Middleware `local-network-only` activo | Accede desde la LAN, no desde VPN/exterior |
| Flux no reconcilia | GitRepository no autenticado | `flux get sources git -A` → revisar secretRef |
| Pod en CrashLoopBackOff RPi5 | OOM (memoria limitada) | Ajustar `resources.limits.memory` en HelmRelease |
