# Ansible - Provisioning de nodos

Ansible se encarga de preparar los nodos RPi5 desde cero: hardening del SO, configuracion de red/kernel, e instalacion de k3s.

---

## Estructura

```
ansible/
├── inventory/
│   └── hosts.yml           # Inventario (rpi5, futuros agentes)
├── playbooks/
│   └── site.yml            # Playbook principal
├── roles/
│   ├── common/             # Hardening base (SSH, UFW, fail2ban, kernel, swap)
│   └── k3s_server/         # Instalacion y configuracion de k3s server
├── requirements.yml        # Colecciones Galaxy necesarias
└── group_vars/             # Variables por grupo (futuro)
```

## Roles

### `common`

Aplica a **todos** los nodos del cluster. Tareas:

| Tarea | Descripcion |
|-------|-------------|
| `packages.yml` | Instala paquetes base, actualiza apt cache |
| `ssh_hardening.yml` | Deshabilita root login, password auth; configura sshd |
| `firewall.yml` | UFW + fail2ban, abre puertos necesarios |
| `kernel.yml` | Carga modulos kernel (overlay, br_netfilter), sysctl para k8s |
| `main.yml` | Deshabilita swap (requisito k8s) |

Configuracion por defecto en `roles/common/defaults/main.yml`.

### `k3s_server`

Aplica solo a hosts en el grupo `k3s_server`. Tareas:

| Tarea | Descripcion |
|-------|-------------|
| `preflight.yml` | Validaciones previas (arch, conectividad) |
| `install.yml` | Descarga binario k3s ARM64 |
| `configure.yml` | Genera config YAML, servicio systemd, copia kubeconfig local |
| `firewall.yml` | Abre puertos k3s (6443, 10250, etc.) en UFW |
| `remote_user.yml` | Crea el usuario `negri-remote` con clave publica para acceso SSH exterior |

Configuracion por defecto en `roles/k3s_server/defaults/main.yml`.

---

## Control de acceso SSH

El acceso SSH se restringe por origen de IP en `sshd_config` usando la sintaxis `AllowUsers user@origen`:

| Usuario | Origen permitido | Gestionado en |
|---------|-----------------|---------------|
| `negri` | Solo LAN (`192.168.1.*`) | `group_vars/all.yml` → `ssh_local_only_users` |
| `negri-remote` | Cualquier IP (`*`) | `group_vars/k3s_server.yml` → `ssh_global_users` |

El `sshd_config` generado contendra:
```
AllowUsers negri@192.168.1.* negri-remote@*
```

> **Importante:** aunque `negri-remote` puede conectar desde el exterior, el router debe estar configurado para redirigir el puerto SSH unicamente al puerto `{{ ssh_port }}` de la RPi5.

### Pasos manuales previos al provisioning

Antes de ejecutar el playbook por primera vez (o al re-provisionar), hay **3 pasos manuales obligatorios**:

```bash
# Paso 1 — Generar un par de claves ED25519 dedicado para negri-remote
ssh-keygen -t ed25519 -C "negri-remote@rpi5" -f ~/.ssh/negri-remote_ed25519
# Genera:
#   ~/.ssh/negri-remote_ed25519       (clave privada — guarda en lugar seguro)
#   ~/.ssh/negri-remote_ed25519.pub   (clave publica — va al vault)

# Paso 2 — Pegar la clave publica en el vault
# Edita ansible/inventory/group_vars/k3s_server/vault.yml
# Sustituye la linea remote_access_user_ssh_pubkey con el contenido de:
cat ~/.ssh/negri-remote_ed25519.pub

# Paso 3 — Cifrar el vault con Ansible Vault
ansible-vault encrypt ansible/inventory/group_vars/k3s_server/vault.yml
# Se pedira una contrasena — guardala en tu gestor de contrasenas
```

A partir de este punto, todos los comandos `ansible-playbook` requieren `--ask-vault-pass`:

```bash
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml \
  --ask-vault-pass
```

Para re-ejecutar solo la parte SSH/usuario remoto:

```bash
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml \
  --ask-vault-pass \
  --tags ssh,remote-user
```

**Notas importantes:**
- k3s version por defecto: `v1.35.1+k3s1`
- Traefik built-in de k3s esta **deshabilitado** (se gestiona via Flux)
- El kubeconfig se copia automaticamente a `~/.kube/config` con la IP `192.168.1.7`

## Inventario

```yaml
# ansible/inventory/hosts.yml
all:
  children:
    k3s_cluster:
      children:
        k3s_server:
          hosts:
            rpi5:
              ansible_connection: local
              ansible_host: 192.168.1.7
              ansible_user: negri
        k3s_agents:
          hosts: {}    # futuros nodos agente
```

## Comandos

```bash
# Instalar colecciones Galaxy
ansible-galaxy collection install -r ansible/requirements.yml

# Verificar conectividad
ansible k3s_server -i ansible/inventory/hosts.yml -m ansible.builtin.ping

# Dry-run (sin cambios)
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --check --diff

# Ejecutar provisioning completo
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml

# Solo k3s (skip common)
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --tags k3s

# Solo hardening
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --ask-vault-pass --tags common

# Solo SSH y usuario remoto
ansible-playbook ansible/playbooks/site.yml \
  -i ansible/inventory/hosts.yml --ask-vault-pass --tags ssh,remote-user
```

> Todos los comandos requieren `--ask-vault-pass` una vez que `ansible/inventory/group_vars/k3s_server/vault.yml` este cifrado.

## Convenciones

- **FQCN obligatorio**: `ansible.builtin.copy`, no `copy`
- **`become: true`** solo a nivel de tarea, no de playbook
- **No usar `command`/`shell`** si hay un modulo nativo
- **Secrets**: via Ansible Vault (`*vault*.yml`), nunca en claro
- Lint: `ansible-lint ansible/`

## Agregar un nuevo nodo

1. Anade el host en `ansible/inventory/hosts.yml` bajo `k3s_agents`
2. Crea el rol `k3s_agent` (pendiente)
3. Descomenta la seccion de agents en `ansible/playbooks/site.yml`
4. Ejecuta el playbook con `--tags k3s_agent`
