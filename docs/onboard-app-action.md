# Onboard App Action

Reusable GitHub Action that automates adding a new app to the homelab k3s cluster.
An app repo triggers the workflow, and a PR appears on the homelab repo with all
Flux CD manifests ready to deploy.

## How it works

```
App Repo                          Homelab Repo
─────────                         ────────────
app-config.yml ──┐
                 │  GitHub Action (reusable workflow)
                 ├──→ Clones homelab repo
                 │    Generates K8s manifests
                 │    Opens PR on homelab repo
                 └──→ PR contains:
                      kubernetes/apps/<name>/*
                      Updated kustomization.yaml
```

## Setup

### 1. Create a fine-grained PAT

Create a GitHub fine-grained Personal Access Token with:
- **Repository access**: Only the homelab repo
- **Permissions**: `Contents: Read and write`, `Pull requests: Read and write`

### 2. Add the secret to the app repo

In the app repo, go to **Settings > Secrets and variables > Actions** and add:
- `HOMELAB_PAT`: The PAT from step 1

### 3. Add `app-config.yml` to the app repo root

See [app-config.yml schema](#app-configyml-schema) below.

### 4. Create the workflow in the app repo

```yaml
# .github/workflows/onboard.yml
name: Onboard to Homelab
on:
  workflow_dispatch:
  push:
    branches: [main]
    paths: [app-config.yml]

jobs:
  onboard:
    uses: negrii/homelab/.github/workflows/onboard-app.yml@main
    secrets:
      HOMELAB_PAT: ${{ secrets.HOMELAB_PAT }}
```

## Workflow inputs

| Input | Default | Description |
|-------|---------|-------------|
| `app-config-path` | `app-config.yml` | Path to the config file in the app repo |
| `homelab-repo` | `negrii/homelab` | Owner/repo of the homelab repository |
| `homelab-branch` | `main` | Base branch of the homelab repo |

## app-config.yml schema

```yaml
# Required fields
name: my-app                    # App name (directory, namespace, resource names)
subdomain: my-app               # DNS: <subdomain>.negri.es
access: local                   # "public" or "local"
port: 8080                      # Service port
type: helm                      # "helm" or "deployment"

# Required for type: helm
helm:
  repository: https://charts.example.com
  chart: my-app
  version: "1.0.0"
  values: {}                    # Optional: HelmRelease values override

# Required for type: deployment
image:
  repository: ghcr.io/user/my-app
  tag: "1.0.0"

# Optional: resource limits (defaults suitable for RPi5)
resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 256Mi

# Optional: Flux image automation
imageAutomation:
  enabled: true
  image: ghcr.io/user/my-app     # Registry to scan
  policy:
    semver: ">=1.0.0"            # SemVer range filter
```

## Generated files

### For `type: helm`

```
kubernetes/apps/<name>/
├── namespace.yaml
├── helmrepository.yaml
├── helmrelease.yaml
├── ingressroute.yaml
├── app-config.yml
├── kustomization.yaml
├── image-repository.yaml    # if imageAutomation.enabled
└── image-policy.yaml        # if imageAutomation.enabled
```

### For `type: deployment`

```
kubernetes/apps/<name>/
├── namespace.yaml
├── deployment.yaml
├── service.yaml
├── ingressroute.yaml
├── app-config.yml
├── kustomization.yaml
├── image-repository.yaml    # if imageAutomation.enabled
└── image-policy.yaml        # if imageAutomation.enabled
```

## Generated manifest patterns

- **IngressRoute**: `entryPoints: [websecure]`, `tls: {}` (uses default TLSStore = wildcard cert)
  - `access: public` → middlewares: `[security-headers]`
  - `access: local` → middlewares: `[local-network-only, security-headers]`
- **HelmRelease**: version pinned, `install.remediation.retries: 3`, `upgrade.cleanupOnFail: true`
- **Image automation**: `ImageRepository` + `ImagePolicy` in `flux-system` namespace, `$imagepolicy` markers in manifests

## Examples

### Helm app (local access)

```yaml
name: grafana
subdomain: grafana
access: local
port: 3000
type: helm
helm:
  repository: https://grafana.github.io/helm-charts
  chart: grafana
  version: "8.0.0"
  values:
    persistence:
      enabled: true
resources:
  requests:
    cpu: 100m
    memory: 128Mi
  limits:
    cpu: 500m
    memory: 512Mi
```

### Container app with image automation (public)

```yaml
name: my-api
subdomain: api
access: public
port: 8080
type: deployment
image:
  repository: ghcr.io/negrii/my-api
  tag: "1.2.0"
resources:
  requests:
    cpu: 50m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 256Mi
imageAutomation:
  enabled: true
  image: ghcr.io/negrii/my-api
  policy:
    semver: ">=1.0.0"
```

## After the PR is merged

1. Flux will automatically reconcile and deploy the app
2. Terraform DNS will pick up the `app-config.yml` and create DNS records
3. If image automation is enabled, Flux will watch for new tags and update manifests

## Complete CI/CD flow with Docker Build

For apps with `type: deployment` and image automation enabled, the full pipeline
uses two reusable workflows together:

```
1. onboard-app.yml    → Generates Flux manifests + ImageRepository + ImagePolicy
2. docker-build.yml   → Builds & pushes images on git tag → Flux detects → auto-deploy
```

### Setting up both workflows in an app repo

```yaml
# .github/workflows/onboard.yml — run once to generate manifests
name: Onboard to Homelab
on:
  workflow_dispatch:
  push:
    branches: [main]
    paths: [app-config.yml]
jobs:
  onboard:
    uses: negrii/homelab/.github/workflows/onboard-app.yml@main
    secrets:
      HOMELAB_PAT: ${{ secrets.HOMELAB_PAT }}
```

```yaml
# .github/workflows/release.yml — run on every release tag
name: Build & Push
on:
  push:
    tags: ["v*"]
permissions:
  contents: read
  packages: write
jobs:
  build:
    uses: negrii/homelab/.github/workflows/docker-build.yml@main
    permissions:
      contents: read
      packages: write
```

See [Docker Build & Push docs](docker-build.md) for full details, inputs, and
troubleshooting.
