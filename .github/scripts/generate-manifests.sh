#!/usr/bin/env bash
# generate-manifests.sh — Generate Flux CD manifests for a new app.
#
# Usage: generate-manifests.sh <app-config-path> <homelab-repo-path>
#
# Reads app-config.yml and creates all necessary K8s manifests under
# <homelab-repo-path>/kubernetes/apps/<name>/
set -euo pipefail

CONFIG="$1"
HOMELAB="$2"

if [[ ! -f "$CONFIG" ]]; then
  echo "ERROR: Config file not found: $CONFIG" >&2
  exit 1
fi

# ── Parse config ───────────────────────────────────────────────────────────────
NAME=$(yq '.name' "$CONFIG")
SUBDOMAIN=$(yq '.subdomain' "$CONFIG")
ACCESS=$(yq '.access' "$CONFIG")
PORT=$(yq '.port' "$CONFIG")
TYPE=$(yq '.type' "$CONFIG")

# Resource defaults (suitable for RPi5)
REQ_CPU=$(yq '.resources.requests.cpu // "50m"' "$CONFIG")
REQ_MEM=$(yq '.resources.requests.memory // "64Mi"' "$CONFIG")
LIM_CPU=$(yq '.resources.limits.cpu // "200m"' "$CONFIG")
LIM_MEM=$(yq '.resources.limits.memory // "256Mi"' "$CONFIG")

# Image automation
IA_ENABLED=$(yq '.imageAutomation.enabled // false' "$CONFIG")
IA_IMAGE=$(yq '.imageAutomation.image // ""' "$CONFIG")
IA_SEMVER=$(yq '.imageAutomation.policy.semver // ">=1.0.0"' "$CONFIG")

APP_DIR="$HOMELAB/kubernetes/apps/$NAME"
mkdir -p "$APP_DIR"

echo "Generating manifests for '$NAME' (type=$TYPE, access=$ACCESS) in $APP_DIR"

# ── Helper: middleware list based on access ────────────────────────────────────
middlewares_yaml() {
  if [[ "$ACCESS" == "local" ]]; then
    cat <<'MIDDLEWARES'
      middlewares:
        - name: local-network-only
          namespace: traefik
        - name: security-headers
          namespace: traefik
MIDDLEWARES
  else
    cat <<'MIDDLEWARES'
      middlewares:
        - name: security-headers
          namespace: traefik
MIDDLEWARES
  fi
}

# ── namespace.yaml ─────────────────────────────────────────────────────────────
cat > "$APP_DIR/namespace.yaml" <<EOF
apiVersion: v1
kind: Namespace
metadata:
  name: $NAME
  labels:
    app.kubernetes.io/name: $NAME
EOF

# ── ingressroute.yaml ─────────────────────────────────────────────────────────
cat > "$APP_DIR/ingressroute.yaml" <<EOF
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata:
  name: $NAME
  namespace: $NAME
spec:
  entryPoints:
    - websecure
  routes:
    - match: Host(\`$SUBDOMAIN.negri.es\`)
      kind: Rule
      services:
        - name: $NAME
          port: $PORT
$(middlewares_yaml)
  tls: {}
EOF

# ── app-config.yml (copy for Terraform DNS) ───────────────────────────────────
cp "$CONFIG" "$APP_DIR/app-config.yml"

# ── Type-specific manifests ────────────────────────────────────────────────────
if [[ "$TYPE" == "helm" ]]; then
  HELM_REPO=$(yq '.helm.repository' "$CONFIG")
  HELM_CHART=$(yq '.helm.chart' "$CONFIG")
  HELM_VERSION=$(yq '.helm.version' "$CONFIG")
  HELM_VALUES=$(yq '.helm.values // {}' "$CONFIG")

  # helmrepository.yaml
  cat > "$APP_DIR/helmrepository.yaml" <<EOF
apiVersion: source.toolkit.fluxcd.io/v1
kind: HelmRepository
metadata:
  name: $NAME
  namespace: $NAME
spec:
  interval: 24h
  url: $HELM_REPO
EOF

  # helmrelease.yaml
  # Build image policy markers if image automation is enabled
  if [[ "$IA_ENABLED" == "true" && "$IA_IMAGE" != "" ]]; then
    IMAGE_VALUES_BLOCK=$(cat <<IMGEOF
    image:
      repository: $IA_IMAGE # {"\$imagepolicy": "flux-system:$NAME:name"}
      tag: $HELM_VERSION # {"\$imagepolicy": "flux-system:$NAME:tag"}
IMGEOF
    )
  else
    IMAGE_VALUES_BLOCK=""
  fi

  cat > "$APP_DIR/helmrelease.yaml" <<EOF
apiVersion: helm.toolkit.fluxcd.io/v2
kind: HelmRelease
metadata:
  name: $NAME
  namespace: $NAME
spec:
  interval: 30m
  chart:
    spec:
      chart: $HELM_CHART
      version: "$HELM_VERSION"
      sourceRef:
        kind: HelmRepository
        name: $NAME
        namespace: $NAME
      interval: 24h
  install:
    remediation:
      retries: 3
  upgrade:
    cleanupOnFail: true
    remediation:
      retries: 3
  values:
    resources:
      requests:
        cpu: $REQ_CPU
        memory: $REQ_MEM
      limits:
        cpu: $LIM_CPU
        memory: $LIM_MEM
EOF

  # Append image values block if present
  if [[ -n "$IMAGE_VALUES_BLOCK" ]]; then
    echo "$IMAGE_VALUES_BLOCK" >> "$APP_DIR/helmrelease.yaml"
  fi

  # Merge user-provided helm.values into spec.values
  if [[ "$HELM_VALUES" != "{}" && "$HELM_VALUES" != "null" ]]; then
    yq -i '.spec.values *= load("'"$CONFIG"'").helm.values' "$APP_DIR/helmrelease.yaml"
  fi

elif [[ "$TYPE" == "deployment" ]]; then
  IMAGE_REPO=$(yq '.image.repository' "$CONFIG")
  IMAGE_TAG=$(yq '.image.tag' "$CONFIG")

  # Build image line with optional policy marker
  if [[ "$IA_ENABLED" == "true" ]]; then
    IMAGE_LINE="image: $IMAGE_REPO:$IMAGE_TAG # {\"\$imagepolicy\": \"flux-system:$NAME\"}"
  else
    IMAGE_LINE="image: $IMAGE_REPO:$IMAGE_TAG"
  fi

  # deployment.yaml
  cat > "$APP_DIR/deployment.yaml" <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: $NAME
  namespace: $NAME
  labels:
    app.kubernetes.io/name: $NAME
spec:
  replicas: 1
  selector:
    matchLabels:
      app.kubernetes.io/name: $NAME
  template:
    metadata:
      labels:
        app.kubernetes.io/name: $NAME
    spec:
      containers:
        - name: $NAME
          $IMAGE_LINE
          ports:
            - containerPort: $PORT
              protocol: TCP
          resources:
            requests:
              cpu: $REQ_CPU
              memory: $REQ_MEM
            limits:
              cpu: $LIM_CPU
              memory: $LIM_MEM
EOF

  # service.yaml
  cat > "$APP_DIR/service.yaml" <<EOF
apiVersion: v1
kind: Service
metadata:
  name: $NAME
  namespace: $NAME
  labels:
    app.kubernetes.io/name: $NAME
spec:
  type: ClusterIP
  selector:
    app.kubernetes.io/name: $NAME
  ports:
    - port: $PORT
      targetPort: $PORT
      protocol: TCP
EOF
fi

# ── Image automation resources (optional) ──────────────────────────────────────
if [[ "$IA_ENABLED" == "true" && "$IA_IMAGE" != "" ]]; then
  cat > "$APP_DIR/image-repository.yaml" <<EOF
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImageRepository
metadata:
  name: $NAME
  namespace: flux-system
spec:
  image: $IA_IMAGE
  interval: 1h
  provider: generic
EOF

  cat > "$APP_DIR/image-policy.yaml" <<EOF
apiVersion: image.toolkit.fluxcd.io/v1beta2
kind: ImagePolicy
metadata:
  name: $NAME
  namespace: flux-system
spec:
  imageRepositoryRef:
    name: $NAME
  policy:
    semver:
      range: "$IA_SEMVER"
EOF
fi

# ── kustomization.yaml ────────────────────────────────────────────────────────
RESOURCES=("namespace.yaml")

if [[ "$TYPE" == "helm" ]]; then
  RESOURCES+=("helmrepository.yaml" "helmrelease.yaml")
elif [[ "$TYPE" == "deployment" ]]; then
  RESOURCES+=("deployment.yaml" "service.yaml")
fi

RESOURCES+=("ingressroute.yaml")

if [[ "$IA_ENABLED" == "true" && "$IA_IMAGE" != "" ]]; then
  RESOURCES+=("image-repository.yaml" "image-policy.yaml")
fi

{
  echo "apiVersion: kustomize.config.k8s.io/v1beta1"
  echo "kind: Kustomization"
  echo "resources:"
  for r in "${RESOURCES[@]}"; do
    echo "  - $r"
  done
} > "$APP_DIR/kustomization.yaml"

echo "Done. Generated $(ls "$APP_DIR" | wc -l) files in $APP_DIR:"
ls -1 "$APP_DIR"
