# Terraform DNS - Gestion automatica de registros DNS

Terraform gestiona los registros DNS de todas las apps del homelab de forma declarativa. Lee los archivos `app-config.yml` de cada app y crea registros en Cloudflare (publicos) o Pi-hole (locales) automaticamente.

---

## Estructura

```
terraform/dns/
├── providers.tf              # Providers Cloudflare + Pi-hole
├── variables.tf              # Variables de entrada
├── main.tf                   # Discovery de apps + data sources
├── cloudflare.tf             # Registros CNAME publicos
├── local-dns.tf              # Registros A locales (Pi-hole): infra + apps
├── outputs.tf                # Outputs informativos
└── terraform.tfvars.example  # Ejemplo de configuracion
```

## Posicion en el flujo de despliegue

Este Terraform se ejecuta **dos veces** a lo largo del ciclo de vida del homelab:

```
Fase 1 — Ansible provisioning (k3s + Pi-hole)
        │
        ▼
Fase 2 — Terraform DNS (bootstrap)          ← AQUI (primera vez)
        │  • Registros de infraestructura fijos: pihole.negri.es, traefik.negri.es
        │  • No hay apps aun, local_apps y public_apps estan vacios
        ▼
Fase 3 — Flux bootstrap (GitOps)
        │  • Flux despliega Traefik, cert-manager, apps
        ▼
Fase 4 — Nueva app incorporada
        │  1. Crea kubernetes/apps/<app>/app-config.yml
        │  2. Crea manifiestos K8s (HelmRelease, IngressRoute)
        │  3. terraform apply                ← AQUI (cada nueva app)
        │  4. git commit + push → Flux despliega
        ▼
        DNS resuelve + TLS activo
```

> **Prerequisito:** Pi-hole debe estar instalado y accesible en `http://192.168.1.7`
> antes de ejecutar `terraform apply` por primera vez. El rol Ansible `pihole`
> también configura los DNS upstream de Pi-hole (Cloudflare 1.1.1.1).

---

## Como funciona

```
┌─────────────────────────────────────────────────────────┐
│  Registros FIJOS (local-dns.tf · infra_services)         │
│  pihole.negri.es   → A → 192.168.1.7                    │
│  traefik.negri.es  → A → 192.168.1.7                    │
└─────────────────────────────────────────────────────────┘

┌─────────────────────────────────────────────────────────┐
│  kubernetes/apps/*/app-config.yml                        │
│          │  fileset() + yamldecode()                     │
│          ▼                                               │
│  access == "public"  →  Cloudflare CNAME → ddns.negri.es │
│  access == "local"   →  Pi-hole A record → 192.168.1.7  │
└─────────────────────────────────────────────────────────┘
```

Terraform usa `fileset()` para descubrir todos los `app-config.yml` bajo `kubernetes/apps/*/`, los parsea con `yamldecode()`, y los particiona en dos grupos:

- **public**: crea un CNAME en Cloudflare apuntando a `ddns.negri.es` (proxied por CDN/WAF)
- **local**: crea un registro A en Pi-hole apuntando a `192.168.1.7`

## app-config.yml

Cada app debe tener un archivo `kubernetes/apps/<app>/app-config.yml`:

```yaml
name: grafana          # identificador de la app
subdomain: grafana     # → grafana.negri.es
access: local          # "public" | "local"
```

| Campo | Tipo | Descripcion |
|-------|------|-------------|
| `name` | string | Identificador unico de la app |
| `subdomain` | string | Subdominio bajo `negri.es` |
| `access` | `"public"` \| `"local"` | Tipo de acceso |

### Ejemplos

**App publica** (accesible desde internet):
```yaml
name: blog
subdomain: blog
access: public
# Resultado: blog.negri.es → CNAME → ddns.negri.es (proxied)
```

**App local** (solo LAN):
```yaml
name: grafana
subdomain: grafana
access: local
# Resultado: grafana.negri.es → A → 192.168.1.7 (via Pi-hole)
```

## Providers

| Provider | Source | Version | Funcion |
|----------|--------|---------|---------|
| Cloudflare | `cloudflare/cloudflare` | `~> 5.0` | Registros CNAME publicos |
| Pi-hole | `ryanwholey/pihole` | `~> 0.0.12` | Registros A locales |

## Variables

| Variable | Default | Sensible | Descripcion |
|----------|---------|----------|-------------|
| `cloudflare_api_token` | — | Si | Token Cloudflare con permiso `Zone:DNS:Edit` |
| `cloudflare_zone_name` | `negri.es` | No | Zona DNS en Cloudflare |
| `pihole_url` | `http://192.168.1.7` | No | URL del admin de Pi-hole |
| `pihole_api_token` | — | Si | Token API de Pi-hole |
| `rpi5_ip` | `192.168.1.7` | No | IP del RPi5 (destino registros locales) |
| `ddns_hostname` | `ddns.negri.es` | No | Hostname DDNS (destino CNAMEs publicos) |
| `apps_config_path` | `../../kubernetes/apps` | No | Ruta relativa a las apps |

## Configuracion de credenciales

Las credenciales se pasan via variables de entorno. **Nunca** en `terraform.tfvars`:

```bash
export TF_VAR_cloudflare_api_token="tu-token-cloudflare"
export TF_VAR_pihole_api_token="tu-token-pihole"
```

### Obtener el token de Cloudflare

1. Ir a [Cloudflare Dashboard](https://dash.cloudflare.com/profile/api-tokens)
2. Crear token con permisos: `Zone:DNS:Edit` para la zona `negri.es`

### Obtener el token de Pi-hole

1. Acceder a Pi-hole admin: `http://192.168.1.7/admin`
2. Settings → API → Show API token

## Uso

```bash
cd terraform/dns

# Inicializar providers
terraform init

# Verificar formato
terraform fmt -check

# Validar configuracion
terraform validate

# Ver plan de cambios
terraform plan

# Aplicar cambios
terraform apply

# Ver registros creados
terraform output app_summary
```

## Outputs

| Output | Descripcion |
|--------|-------------|
| `public_dns_records` | Mapa de registros CNAME creados en Cloudflare |
| `local_dns_records` | Mapa de registros A creados en Pi-hole |
| `app_summary` | Resumen: total de apps, listado publicas y locales |

Ejemplo de `app_summary`:
```
{
  total_apps  = 3
  public_apps = ["blog.negri.es", "api.negri.es"]
  local_apps  = ["grafana.negri.es"]
}
```

## Notas importantes

- `ddns.negri.es` **no** esta gestionado por Terraform — lo actualiza un cliente DDNS externo
- Los registros Cloudflare publicos se crean con `proxied = true` (CDN/WAF activo)
- El TTL de registros proxied es automatico (`ttl = 1`)
- Terraform no gestiona los manifiestos K8s — solo los registros DNS
- Ejecuta `terraform plan` siempre antes de `apply` para verificar cambios
- Los registros de infraestructura (`pihole`, `traefik`) estan en `local-dns.tf` como `infra_services` — son independientes del discovery de apps y siempre se crean

## Workflow completo para una nueva app

1. Crea `kubernetes/apps/mi-app/app-config.yml`
2. Crea los manifiestos K8s (namespace, helmrelease, ingressroute)
3. Ejecuta `cd terraform/dns && terraform plan` para verificar
4. Ejecuta `terraform apply` para crear el registro DNS
5. Commit y push — Flux despliega la app, DNS ya resuelve

## Bootstrap inicial (primera vez)

Antes de ejecutar Terraform por primera vez, Pi-hole debe estar operativo:

```bash
# 1. Provisionar nodo con Ansible (instala k3s + configura Pi-hole upstream DNS)
ansible-playbook ansible/playbooks/site.yml -i ansible/inventory/hosts.yml

# 2. Instalar Pi-hole manualmente o via Helm en k3s
#    (ver docs/kubernetes.md)

# 3. Exportar credenciales
export TF_VAR_cloudflare_api_token="tu-token"
export TF_VAR_pihole_api_token="tu-token-pihole"

# 4. Aplicar — crea registros de infra (pihole + traefik) aunque no haya apps aun
cd terraform/dns
terraform init
terraform apply

# 5. Verificar
terraform output app_summary
```
