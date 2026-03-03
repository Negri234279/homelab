# Kubernetes - Cluster k3s con Flux CD v2

El cluster k3s se gestiona mediante GitOps con Flux CD v2. Todos los manifiestos viven en `kubernetes/` y Flux los reconcilia automaticamente.

---

## Estructura

```
kubernetes/
├── flux-system/                          # Configuracion base de Flux
│   ├── gotk-components.yaml              # Generado por flux bootstrap
│   ├── gotk-sync.yaml                    # Generado por flux bootstrap
│   ├── kustomization.yaml                # Punto de entrada de Flux
│   ├── infrastructure-controllers.yaml   # Kustomization: HelmReleases
│   ├── infrastructure-configs.yaml       # Kustomization: configs post-install
│   ├── apps.yaml                         # Kustomization: aplicaciones
│   └── image-automation.yaml             # Kustomization: image automation
├── infrastructure/
│   ├── controllers/                      # HelmReleases de infraestructura
│   │   ├── cert-manager/                 # cert-manager v1.15.3
│   │   └── traefik/                      # Traefik v3 (chart 32.1.1)
│   └── configs/                          # Configuraciones post-install
│       ├── cert-manager/                 # ClusterIssuers, Certificate wildcard
│       └── traefik/                      # Middlewares, TLSStore
├── image-automation/                     # Image update automation
│   ├── kustomization.yaml
│   ├── image-update-automation.yaml      # Commits automaticos de tags
│   └── _example-app.yaml                # Ejemplo ImageRepository + ImagePolicy
└── apps/                                 # Aplicaciones del usuario
    ├── kustomization.yaml                # Indice de apps
    └── <app-name>/                       # Una carpeta por app
        ├── app-config.yml                # Config DNS (Terraform)
        ├── namespace.yaml
        ├── helmrelease.yaml
        └── ingressroute.yaml
```

## Pipeline de Flux

Flux aplica los recursos en orden gracias a `dependsOn`:

```
infrastructure-controllers  ──▶  infrastructure-configs  ──▶  apps
     (cert-manager,           │     (ClusterIssuers,           (tus apps)
      Traefik HelmReleases)   │      Middlewares,
                              │      Certificate wildcard)
                              └──▶  image-automation
                                     (ImageUpdateAutomation)
```

`wait: true` en `infrastructure-controllers` asegura que los CRDs esten disponibles antes de aplicar configs.

## Componentes de infraestructura

### cert-manager

- **Version**: v1.15.3
- **Namespace**: `cert-manager`
- **ClusterIssuers**: `letsencrypt-staging`, `letsencrypt-prod`
- **Challenge**: DNS-01 via Cloudflare API
- **Certificate**: wildcard `*.negri.es` en namespace `traefik`
- **Secret TLS**: `wildcard-negri-es-tls` (namespace `traefik`)

### Traefik v3

- **Chart**: v32.1.1
- **Namespace**: `traefik`
- **ExternalIPs**: `192.168.1.7` (servicelb deshabilitado)
- **CRDs**: `IngressRoute`, `Middleware`, `TLSStore`

### Middlewares disponibles

| Middleware | Namespace | Uso |
|------------|-----------|-----|
| `local-network-only` | `traefik` | IPAllowList RFC1918 — solo acceso LAN |
| `security-headers` | `traefik` | HSTS, frameDeny, contentTypeNosniff |
| `cloudflare-real-ip` | `traefik` | forwardedHeaders para IPs reales de Cloudflare |

### TLSStore

El `TLSStore` default apunta al Secret `wildcard-negri-es-tls`. Las IngressRoutes **no necesitan** especificar `secretName` — usan el wildcard automaticamente.

## Patrones IngressRoute

### App publica (accesible desde internet via Cloudflare)

```yaml
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: mi-app
  namespace: mi-app
spec:
  entryPoints: [websecure]
  routes:
    - match: Host(`mi-app.negri.es`)
      kind: Rule
      services:
        - name: mi-app
          port: 80
      middlewares:
        - name: security-headers
          namespace: traefik
  tls: {}   # usa TLSStore default (wildcard)
```

### App local (solo LAN)

```yaml
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: mi-app
  namespace: mi-app
spec:
  entryPoints: [websecure]
  routes:
    - match: Host(`mi-app.negri.es`)
      kind: Rule
      services:
        - name: mi-app
          port: 80
      middlewares:
        - name: local-network-only
          namespace: traefik
        - name: security-headers
          namespace: traefik
  tls: {}
```

## Agregar una nueva app

1. Crea la carpeta `kubernetes/apps/<app-name>/`
2. Anade los manifiestos: `namespace.yaml`, `helmrelease.yaml`, `ingressroute.yaml`
3. Crea `app-config.yml` para DNS automatico (ver [terraform-dns.md](terraform-dns.md))
4. Referencia la app en `kubernetes/apps/kustomization.yaml`
5. (Opcional) Anade `ImageRepository` + `ImagePolicy` para auto-update de tags (ver [image-automation.md](image-automation.md))
6. Commit y push — Flux reconcilia automaticamente

## Secrets (SOPS)

Los secrets se cifran con SOPS + age. La configuracion esta en `.sops.yaml` en la raiz del repo.

```bash
# Cifrar un secret
sops --encrypt --in-place kubernetes/apps/mi-app/secret.yaml

# Descifrar (solo para debug local)
sops --decrypt kubernetes/apps/mi-app/secret.yaml
```

Flux descifra automaticamente usando el secret `sops-age` en namespace `flux-system`.

## Comandos utiles

```bash
# Estado general de Flux
flux check
flux get all -A

# Reconciliar manualmente
flux reconcile source git flux-system
flux reconcile kustomization apps --with-source

# Ver recursos
kubectl get helmreleases -A
kubectl get certificates -A
kubectl get ingressroutes -A
kubectl get middlewares -A

# Logs
kubectl logs -n cert-manager deploy/cert-manager -f
kubectl logs -n traefik deploy/traefik -f
```

## Reglas

- Todas las imagenes deben soportar `linux/arm64`
- Siempre especificar `resources.requests` y `resources.limits` (RPi5 tiene 8GB RAM)
- Namespaces explicitos en cada recurso
- Pinear versiones de charts en HelmRelease (`chart.spec.version`)
- Usar `IngressRoute` CRDs de Traefik v3, no `Ingress` estandar
