Agrega una nueva aplicación al cluster k3s siguiendo la estructura de Flux CD v2.
La app se llama: $ARGUMENTS

Pasos:
1. Crea el directorio en `kubernetes/apps/<nombre>/`
2. Crea un `HelmRelease` si es un Helm chart, o `Kustomization` si son manifiestos raw
3. Crea el `IngressRoute` de Traefik v3 con TLS usando el wildcard cert `*.negri.es`
4. Agrega el namespace si no existe
5. Asegura que los recursos tienen limits apropiados para RPi5 (ARM64, ~8GB RAM total)
6. Registra la app en la Kustomization padre correspondiente