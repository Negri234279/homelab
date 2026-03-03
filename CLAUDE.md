# Homelab Infrastructure as Code — RPi5

## Qué es este proyecto
Infraestructura doméstica declarativa sobre Raspberry Pi 5 (ARM64).
Cluster k3s gestionado con GitOps (Flux CD v2), provisionado con Ansible,
y DNS/certificados gestionados con Terraform + Cloudflare + Let's Encrypt.

## Stack
- **OS nodos**: Raspberry Pi OS Lite (Debian Bookworm ARM64) o Ubuntu Server 24.04 ARM64
- **Cluster**: k3s (Kubernetes ligero ARM64)
- **GitOps**: Flux CD v2 — deploy y sync automático desde este repo
- **Ingress**: Traefik v3 (reverse proxy + TLS termination)
- **Certificados**: cert-manager + Let's Encrypt (DNS-01 challenge via Cloudflare API)
- **Wildcard cert**: `*.negri.es`
- **DNS público**: Cloudflare (gestionado via Terraform)
- **DNS local**: Pi-hole (gestionado via Terraform)
- **IaC nodos**: Ansible (provisioning RPi5 y futuros nodos)
- **IaC DNS**: Terraform (registros DNS declarativos)
- **Registry**: DockerHub / ghcr.io
- **Image updates**: Flux Image Automation (auto-update de image tags en git)

## Estructura del repo
<!-- Adapta esto a tu estructura real -->
├── ansible/              # Playbooks y roles para provisioning de nodos
│   ├── inventory/        # Inventario de hosts (RPi5, futuros nodos)
│   ├── roles/            # Roles reutilizables (k3s, common, security...)
│   ├── playbooks/        # Playbooks principales
│   └── group_vars/       # Variables por grupo
├── terraform/            # IaC para DNS
│   ├── cloudflare/       # Registros DNS públicos
│   └── pihole/           # Registros DNS locales
├── kubernetes/           # Manifiestos K8s organizados por Flux
│   ├── flux-system/      # Configuración base de Flux CD
│   ├── infrastructure/   # Traefik, cert-manager, ingress configs
│   ├── apps/             # HelmReleases y Kustomizations de apps
│   └── image-automation/ # Flux image policies y update automation
└── docs/                 # Documentación del proyecto

## Comandos frecuentes

### Ansible
```bash
# Lint de playbooks
ansible-lint ansible/
# Dry-run de un playbook
ansible-playbook ansible/playbooks/site.yml --check --diff -i ansible/inventory/hosts.yml
# Ejecutar playbook
ansible-playbook ansible/playbooks/site.yml -i ansible/inventory/hosts.yml
# Solo un rol/tag específico
ansible-playbook ansible/playbooks/site.yml -i ansible/inventory/hosts.yml --tags k3s
```

### Terraform
```bash
cd terraform/cloudflare && terraform init && terraform plan
cd terraform/cloudflare && terraform apply
cd terraform/pihole && terraform init && terraform plan
```

### Kubernetes / Flux
```bash
# Verificar estado de Flux
flux check
flux get all
# Reconciliar manualmente
flux reconcile source git flux-system
flux reconcile kustomization apps
# Verificar recursos
kubectl get helmreleases -A
kubectl get certificates -A
kubectl get ingressroutes -A   # Traefik CRDs
```

## Reglas importantes
- **NUNCA** incluyas secrets, tokens o API keys en código. Usa Ansible Vault, Kubernetes Secrets (sealed-secrets o SOPS), o variables de entorno
- Los manifiestos K8s deben ser compatibles con Flux CD v2 (Kustomization + HelmRelease CRDs)
- Traefik v3 usa `IngressRoute` CRDs, NO el recurso `Ingress` estándar (a menos que se especifique)
- Todo YAML debe ser válido y pasar linting antes de commit
- Ansible: sigue las best practices de ansible-lint (FQCN para módulos, sin command/shell innecesarios)
- Terraform: usa formato `terraform fmt` y valida con `terraform validate`
- ARM64: todas las imágenes Docker deben soportar `linux/arm64`
- Commits semánticos: `feat:`, `fix:`, `docs:`, `infra:`, `refactor:`

## Contexto de red
- Dominio público: `negri.es` (Cloudflare)
- Wildcard TLS: `*.negri.es` (cert-manager + DNS-01)
- Red local: Pi-hole como DNS resolver
- Las apps expuestas a internet pasan por Cloudflare → Traefik
- Las apps solo locales resuelven via Pi-hole → Traefik
- Ip rpi5 (192.168.1.7)