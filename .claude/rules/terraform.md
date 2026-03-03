---
globs: ["terraform/**/*.tf", "terraform/**/*.tfvars"]
---
- Usa `terraform fmt` como estándar de formato
- Declara `required_providers` con versiones pinneadas
- Usa `variables.tf` para inputs y `outputs.tf` para outputs
- Los secrets se pasan via variables de entorno `TF_VAR_*`, nunca hardcodeados
- Usa data sources en vez de hardcodear IDs de recursos
- Nombra recursos con snake_case descriptivo