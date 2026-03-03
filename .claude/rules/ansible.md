---
globs: ["ansible/**/*.yml", "ansible/**/*.yaml"]
---
- Usa FQCN (Fully Qualified Collection Names) para todos los módulos Ansible
  (ej: `ansible.builtin.copy`, no `copy`)
- Prefiere `ansible.builtin.template` sobre `ansible.builtin.copy` para archivos con variables
- Usa `become: true` solo cuando sea necesario, no a nivel de playbook completo
- Handlers deben tener nombres descriptivos y usar `listen` cuando aplique
- Usa `ansible.builtin.assert` para validar pre-condiciones
- No uses `command` o `shell` si existe un módulo nativo para la tarea
- Las variables sensibles van en archivos vault (`*vault*.yml`)