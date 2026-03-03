# Docker Build & Push — Reusable Workflow

Reusable GitHub Actions workflow that builds multi-platform Docker images
(ARM64 + AMD64) and pushes them to ghcr.io. Designed to work with Flux image
automation so new tags are automatically deployed to the k3s cluster.

## End-to-end flow

```
App repo: git tag v1.2.3 → push
    ↓
GitHub Actions: docker-build.yml (reusable, lives in homelab)
    ↓
Build multi-platform image (arm64 + amd64) → push to ghcr.io with tag "1.2.3"
    ↓
Flux ImageRepository detects new tag in ghcr.io
    ↓
Flux ImagePolicy matches "1.2.3" via SemVer filter
    ↓
Flux ImageUpdateAutomation commits updated tag to homelab repo
    ↓
Flux reconciles → new image deployed on k3s cluster
```

## Quick start

### 1. Create the workflow in your app repo

```yaml
# .github/workflows/release.yml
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

That's it. No extra secrets needed — `GITHUB_TOKEN` handles ghcr.io authentication.

### 2. Tag a release

```bash
git tag v1.0.0
git push origin v1.0.0
```

This produces the image `ghcr.io/<owner>/<repo>:1.0.0` (note: `v` prefix is stripped).

## Workflow inputs

| Input | Default | Description |
|-------|---------|-------------|
| `image-name` | `ghcr.io/{owner}/{repo}` | Full image name. Override for custom naming. |
| `dockerfile` | `./Dockerfile` | Path to the Dockerfile |
| `context` | `.` | Docker build context path |
| `platforms` | `linux/arm64,linux/amd64` | Target platforms (comma-separated) |

### Example with custom inputs

```yaml
jobs:
  build:
    uses: negrii/homelab/.github/workflows/docker-build.yml@main
    permissions:
      contents: read
      packages: write
    with:
      dockerfile: ./docker/Dockerfile.prod
      context: .
      platforms: linux/arm64
```

## Tags produced

For a git tag `v1.2.3`, the workflow produces:

| Tag | Example | Purpose |
|-----|---------|---------|
| `{{version}}` | `1.2.3` | Exact SemVer (used by Flux ImagePolicy) |
| `{{major}}.{{minor}}` | `1.2` | Floating minor tag |
| `latest` | `latest` | Only on default branch tags |

## How it integrates with Flux

### Prerequisites

Your app must be onboarded with image automation enabled. In your `app-config.yml`:

```yaml
imageAutomation:
  enabled: true
  image: ghcr.io/negrii/my-app
  policy:
    semver: ">=1.0.0"
```

The [onboard-app workflow](onboard-app-action.md) generates the required
`ImageRepository` and `ImagePolicy` resources.

### What happens after push

1. **ghcr.io** receives the new image tag (e.g. `1.2.3`)
2. **Flux ImageRepository** scans ghcr.io and finds the new tag
3. **Flux ImagePolicy** evaluates the SemVer filter and selects `1.2.3`
4. **Flux ImageUpdateAutomation** updates the `$imagepolicy` marker in the
   app's manifest and commits to the homelab repo
5. **Flux Kustomization** reconciles and deploys the new image

## Troubleshooting

### ghcr.io permission denied

The calling workflow must declare `packages: write` permission:

```yaml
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

Both the top-level and job-level permissions are needed for reusable workflows.

### ARM64 build is slow

Multi-platform builds using QEMU emulation are inherently slower than native
builds. The workflow uses GitHub Actions cache (`cache-from: type=gha`) to
speed up subsequent builds. First builds may take 10-15 minutes.

To build only for ARM64 (skip AMD64):

```yaml
with:
  platforms: linux/arm64
```

### Image not picked up by Flux

1. Check the image is public or that Flux has pull credentials:
   ```bash
   flux get image repository -A
   ```
2. Verify the ImagePolicy matches the tag format:
   ```bash
   flux get image policy -A
   ```
3. Force a scan:
   ```bash
   flux reconcile image repository <name> -n flux-system
   ```

### Tag format mismatch

The workflow strips the `v` prefix: `v1.2.3` → `1.2.3`. Ensure your Flux
`ImagePolicy` semver range matches (e.g. `>=1.0.0`, not `>=v1.0.0`).
