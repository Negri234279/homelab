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
| `ssh_keys.yml` | Genera par ED25519 para `negri` y lo añade a su propio `authorized_keys` (SSH loopback) |
| `ssh_hardening.yml` | Deshabilita root login, password auth; configura sshd |
| `firewall.yml` | UFW + fail2ban, abre puertos necesarios |
| `kernel.yml` | Carga modulos kernel (overlay, br_netfilter), sysctl para k8s |
| `main.yml` | Deshabilita swap (requisito k8s) |

Configuracion por defecto en `roles/common/defaults/main.yml`.

> **`ssh_keys.yml` es idempotente**: si ya existe `/home/negri/.ssh/id_ed25519`, no la sobreescribe. La clave generada es útil para conectar desde la RPi5 hacia futuros nodos agente.

### `k3s_server`

Aplica solo a hosts en el grupo `k3s_server`. Tareas:

| Tarea | Descripcion |
|-------|-------------|
| `preflight.yml` | Validaciones previas (arch, conectividad) |
| `install.yml` | Descarga binario k3s ARM64 |
| `configure.yml` | Genera config YAML, servicio systemd, copia kubeconfig local |
| `firewall.yml` | Abre puertos k3s (6443, 10250, etc.) en UFW |

> `remote_user.yml` existe en el rol pero no esta activo. Ver seccion [Acceso SSH desde el exterior](#acceso-ssh-desde-el-exterior-pendiente) para retomarlo cuando sea necesario.

Configuracion por defecto en `roles/k3s_server/defaults/main.yml`.

---

## Control de acceso SSH

El acceso SSH se restringe por origen de IP en `sshd_config` usando la sintaxis `AllowUsers user@origen`:

| Usuario | Origen permitido | Gestionado en |
|---------|-----------------|---------------|
| `negri` | Solo LAN (`192.168.1.*`) | `group_vars/all.yml` → `ssh_local_only_users` |

El `sshd_config` generado contendra:
```
AllowUsers negri@192.168.1.*
```

### Acceso SSH desde el exterior (pendiente)

El rol `k3s_server` incluye `tasks/remote_user.yml` preparado para crear un usuario `negri-remote` con acceso SSH desde cualquier IP. Cuando se quiera activar:

1. Descomentar/añadir `ssh_global_users` en `group_vars/k3s_server.yml`
2. Añadir las variables `remote_access_user*` en `k3s_server/defaults/main.yml`
3. Poner la clave pública en `group_vars/k3s_server/vault.yml` y cifrarlo
4. Reactivar el `import_tasks: remote_user.yml` en `k3s_server/tasks/main.yml`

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
  -i ansible/inventory/hosts.yml --tags common
```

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
