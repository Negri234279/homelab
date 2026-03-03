# Gestion de credenciales

Los datos sensibles del homelab se gestionan con diferentes mecanismos segun el contexto:

| Contexto | Herramienta | Almacenamiento |
|----------|-------------|----------------|
| Kubernetes (Flux) | SOPS + age | Cifrado en git |
| Terraform | Variables de entorno | `TF_VAR_*` (nunca en git) |
| Ansible | Ansible Vault | Archivos `*vault*.yml` cifrados |

---

## SOPS + age (Kubernetes)

Los datos sensibles de Kubernetes se cifran con [SOPS](https://github.com/getsops/sops) usando claves [age](https://github.com/FiloSottile/age) y se almacenan cifrados en el repositorio. Flux los descifra automaticamente al reconciliar.

### Setup inicial

```bash
# 1. Instalar age
# Linux/WSL
curl -Lo age.tar.gz \
  https://github.com/FiloSottile/age/releases/latest/download/age-v1.1.1-linux-amd64.tar.gz
tar xf age.tar.gz && sudo mv age/age* /usr/local/bin/

# 2. Generar clave
mkdir -p ~/.config/sops/age
age-keygen -o ~/.config/sops/age/keys.txt
# Apunta la clave publica: age1xxxxxxx...

# 3. Actualizar .sops.yaml con tu clave publica
# Edita el campo age: en .sops.yaml (raiz del repo)

# 4. Crear la clave en el cluster (para que Flux descifre)
kubectl create secret generic sops-age \
  --namespace=flux-system \
  --from-file=age.agekey=$HOME/.config/sops/age/keys.txt
```

### Configuracion (.sops.yaml)

```yaml
creation_rules:
  - path_regex: kubernetes/.*secret.*\.yaml$
    age: "age1tu-clave-publica-aqui"
  - path_regex: kubernetes/.*vault.*\.yaml$
    age: "age1tu-clave-publica-aqui"
```

Los archivos que coincidan con los patrones se cifran automaticamente.

### Uso diario

```bash
# Cifrar antes de commit
sops --encrypt --in-place kubernetes/apps/mi-app/my-secret.yaml

# Descifrar para edicion local
sops --decrypt kubernetes/apps/mi-app/my-secret.yaml

# Editar in-place (descifra, abre editor, recifra)
sops kubernetes/apps/mi-app/my-secret.yaml

# Verificar que esta cifrado (debe mostrar metadata sops)
head -20 kubernetes/apps/mi-app/my-secret.yaml
```

### Flux y SOPS

Las Kustomizations de Flux que necesitan descifrar deben incluir:

```yaml
spec:
  decryption:
    provider: sops
    secretRef:
      name: sops-age
```

## Variables de entorno (Terraform)

Los tokens de Terraform **nunca** se guardan en archivos. Se pasan via `TF_VAR_*`:

```bash
export TF_VAR_cloudflare_api_token="tu-token"
export TF_VAR_pihole_api_token="tu-token"
```

Ver [terraform-dns.md](terraform-dns.md) para detalles.

## Ansible Vault

Las variables sensibles de Ansible se guardan en archivos `vault.yml` cifrados con `ansible-vault`.

### Vault activos

| Archivo | Contenido |
|---------|----------|
| `ansible/inventory/group_vars/k3s_server/vault.yml` | Clave publica SSH de `negri-remote` |

### Gestion del vault de k3s_server

```bash
# Ver / editar contenido
ansible-vault edit ansible/inventory/group_vars/k3s_server/vault.yml

# Cambiar contrasena del vault
ansible-vault rekey ansible/inventory/group_vars/k3s_server/vault.yml

# Cifrar por primera vez (tras rellenar la clave publica)
ansible-vault encrypt ansible/inventory/group_vars/k3s_server/vault.yml

# Descifrar temporalmente (nunca dejes el archivo sin cifrar en git)
ansible-vault decrypt ansible/inventory/group_vars/k3s_server/vault.yml
```

### Estructura del vault

```yaml
# ansible/inventory/group_vars/k3s_server/vault.yml
remote_access_user_ssh_pubkey: "ssh-ed25519 AAAA... negri-remote@rpi5"
```

### Generar clave para negri-remote

```bash
ssh-keygen -t ed25519 -C "negri-remote@rpi5" -f ~/.ssh/negri-remote_ed25519
# Copia el contenido de ~/.ssh/negri-remote_ed25519.pub al vault
# Guarda ~/.ssh/negri-remote_ed25519 (privada) fuera del repo
```

### Uso con ansible-playbook

```bash
# Contrasena interactiva
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --ask-vault-pass

# Contrasena desde fichero (util en CI)
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --vault-password-file ~/.ansible_vault_pass
```

### Crear nuevos vaults

```bash
# Crear archivo vault
ansible-vault create ansible/inventory/group_vars/all/vault.yml

# Editar
ansible-vault edit ansible/inventory/group_vars/all/vault.yml

# Ejecutar playbook con vault
ansible-playbook site.yml --ask-vault-pass
```

## Credenciales en este repo

| Credencial | Mecanismo | Ubicacion |
|------------|-----------|-----------|
| Cloudflare API token (cert-manager) | SOPS | `kubernetes/infrastructure/configs/cert-manager/cloudflare-secret.yaml` |
| Cloudflare API token (Terraform) | `TF_VAR_cloudflare_api_token` | Variable de entorno |
| Pi-hole API token (Terraform) | `TF_VAR_pihole_api_token` | Variable de entorno |
| age private key | Fichero local | `~/.config/sops/age/keys.txt` |
| GitHub token (Flux bootstrap) | Variable de entorno | `GITHUB_TOKEN` |

## Reglas de seguridad

- **NUNCA** hacer commit de datos sensibles en claro
- `.gitignore` incluye `terraform.tfvars` como proteccion adicional
- Verificar que los archivos estan cifrados antes de push: `head -20 <file>` debe mostrar metadata SOPS
- Rotar tokens periodicamente
- Usar tokens con permisos minimos (principle of least privilege)
