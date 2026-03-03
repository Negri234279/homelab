# Image Automation - Actualizacion automatica de imagenes

Flux Image Automation escanea registries de contenedores (DockerHub, ghcr.io) y actualiza automaticamente los tags de imagenes en los manifiestos del repo, creando commits en `main`.

---

## Como funciona

```
DockerHub / ghcr.io
      │  nuevo tag publicado (e.g., 1.2.3)
      ▼
ImageRepository (scan cada 1h)
      │  detecta tags disponibles
      ▼
ImagePolicy (filtro SemVer)
      │  selecciona el tag mas reciente que cumpla la policy
      ▼
ImageUpdateAutomation
      │  actualiza el manifiesto en git (strategy: Setters)
      │  commit automatico a main
      ▼
Flux reconcilia el cambio
      │  aplica el nuevo tag en el cluster
      ▼
Pod actualizado con la nueva imagen
```

## Estructura

```
kubernetes/
├── flux-system/
│   └── image-automation.yaml       # Flux Kustomization
├── image-automation/
│   ├── kustomization.yaml          # Indice de recursos
│   ├── image-update-automation.yaml # ImageUpdateAutomation (commits a git)
│   └── _example-app.yaml           # Ejemplo de ImageRepository + ImagePolicy
```

## Componentes

### ImageUpdateAutomation

Configurado en `kubernetes/image-automation/image-update-automation.yaml`. Define como Flux hace commits cuando detecta nuevos tags:

| Campo | Valor |
|-------|-------|
| Interval | 30m |
| Branch | `main` |
| Commit author | `fluxcdbot <fluxcdbot@negri.es>` |
| Strategy | Setters (markers en YAML) |
| Path | `./kubernetes` |

Formato de commit:
```
chore(images): update oldimage:1.0.0 -> newimage:1.1.0
```

### ImageRepository

Escanea un registry en busca de nuevos tags. Se crea **por cada app** que quiera auto-update.

```yaml
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImageRepository
metadata:
  name: myapp
  namespace: flux-system
spec:
  image: docker.io/library/myapp
  interval: 1h
  provider: generic
```

| Campo | Descripcion |
|-------|-------------|
| `image` | Ruta completa de la imagen (sin tag) |
| `interval` | Frecuencia de escaneo del registry |
| `provider` | `generic` para DockerHub/ghcr.io, `aws` para ECR, `gcp` para GCR |

### ImagePolicy

Define que tags son validos para actualizar. Se crea **por cada app**.

```yaml
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImagePolicy
metadata:
  name: myapp
  namespace: flux-system
spec:
  imageRepositoryRef:
    name: myapp
  policy:
    semver:
      range: ">=1.0.0"
```

Ejemplos de rangos SemVer:

| Rango | Significado |
|-------|-------------|
| `>=1.0.0` | Cualquier version >= 1.0.0 |
| `^1.0.0` | Compatible con 1.x.x (no sube a 2.0.0) |
| `~1.2.0` | Compatible con 1.2.x (no sube a 1.3.0) |
| `>=1.0.0 <2.0.0` | Rango explicito |

### Markers (Setters)

Los markers indican a Flux que campos del YAML debe actualizar. Se colocan como comentarios al final de la linea:

```yaml
# En un HelmRelease
spec:
  values:
    image:
      repository: docker.io/library/myapp # {"$imagepolicy": "flux-system:myapp:name"}
      tag: 1.0.0                          # {"$imagepolicy": "flux-system:myapp:tag"}
```

```yaml
# En un Deployment
spec:
  containers:
    - name: myapp
      image: docker.io/library/myapp:1.0.0 # {"$imagepolicy": "flux-system:myapp"}
```

Formatos de marker:

| Marker | Resultado |
|--------|-----------|
| `{"$imagepolicy": "flux-system:myapp"}` | `docker.io/library/myapp:1.2.3` (imagen completa) |
| `{"$imagepolicy": "flux-system:myapp:tag"}` | `1.2.3` (solo tag) |
| `{"$imagepolicy": "flux-system:myapp:name"}` | `docker.io/library/myapp` (solo nombre) |

## Anadir image automation a una app

1. Crea `ImageRepository` + `ImagePolicy` en el directorio de la app (usa `_example-app.yaml` como referencia)
2. Anade los recursos al `kustomization.yaml` de la app
3. Anade markers `$imagepolicy` en el HelmRelease o Deployment
4. Commit y push — Flux empieza a escanear el registry

Ejemplo completo para una app `blog`:

```yaml
# kubernetes/apps/blog/image-repository.yaml
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImageRepository
metadata:
  name: blog
  namespace: flux-system
spec:
  image: ghcr.io/negri234279/blog
  interval: 1h
  provider: generic
---
# kubernetes/apps/blog/image-policy.yaml
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImagePolicy
metadata:
  name: blog
  namespace: flux-system
spec:
  imageRepositoryRef:
    name: blog
  policy:
    semver:
      range: "^1.0.0"
```

Y en el HelmRelease:

```yaml
# kubernetes/apps/blog/helmrelease.yaml
spec:
  values:
    image:
      repository: ghcr.io/negri234279/blog # {"$imagepolicy": "flux-system:blog:name"}
      tag: 1.0.0                           # {"$imagepolicy": "flux-system:blog:tag"}
```

## Prerequisitos

Los controllers `image-reflector-controller` e `image-automation-controller` deben estar instalados en el cluster. Se activan durante el bootstrap de Flux:

```bash
flux bootstrap github \
  --owner=Negri234279 \
  --repository=homelab \
  --branch=main \
  --path=kubernetes/flux-system \
  --personal \
  --components-extra=image-reflector-controller,image-automation-controller
```

Si el cluster ya tiene Flux instalado sin estos componentes, re-ejecuta el bootstrap con `--components-extra`.

## Pipeline de Flux

```
infrastructure-controllers  ──▶  infrastructure-configs  ──▶  apps
                                                          ──▶  image-automation
```

`image-automation` depende de `infrastructure-controllers` (necesita que los CRDs esten disponibles).

## Comandos utiles

```bash
# Ver todos los recursos de image automation
flux get images all

# Ver ImageRepositories
kubectl get imagerepositories -A

# Ver ImagePolicies (muestra el tag seleccionado)
kubectl get imagepolicies -A

# Ver ImageUpdateAutomation
kubectl get imageupdateautomations -A

# Forzar scan de un ImageRepository
flux reconcile image repository myapp

# Ver logs del image-reflector-controller
kubectl logs -n flux-system deploy/image-reflector-controller -f

# Ver logs del image-automation-controller
kubectl logs -n flux-system deploy/image-automation-controller -f
```

## Troubleshooting

| Sintoma | Causa probable | Solucion |
|---------|----------------|----------|
| ImageRepository en `False` | Imagen no existe o sin permisos | Verificar URL de imagen y credenciales |
| ImagePolicy sin tag seleccionado | Ningun tag cumple el rango SemVer | Verificar rango y tags publicados |
| No se genera commit | Markers mal formateados | Verificar sintaxis `$imagepolicy` exacta |
| Commit generado pero no aplicado | Flux no reconcilia | `flux reconcile source git flux-system` |
| Error de autenticacion al registry | Registry privado sin secretRef | Crear Secret con credenciales y referenciarlo en ImageRepository |

### Registries privados

Para registries que requieren autenticacion:

```bash
# Crear secret con credenciales
kubectl create secret docker-registry ghcr-credentials \
  --namespace=flux-system \
  --docker-server=ghcr.io \
  --docker-username=Negri234279 \
  --docker-password=ghp_xxx
```

```yaml
# Referenciarlo en el ImageRepository
spec:
  secretRef:
    name: ghcr-credentials
```
