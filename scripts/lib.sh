#!/usr/bin/env bash
# Shared helpers for the TaborApp infrastructure scripts. Source it, do not run it.
# All paths are relative to the taborapp-infra directory (the scripts cd into it).

# Git Bash on Windows rewrites arguments that look like Unix paths (e.g. "/api/members");
# switch that off - everything here uses relative paths.
export MSYS_NO_PATHCONV=1
export MSYS2_ARG_CONV_EXCL="*"

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$INFRA_DIR" || exit 1

# Pinned versions of third-party components.
GATEWAY_API_VERSION="v1.6.3"
TRAEFIK_CHART_VERSION="42.4.0"
CERT_MANAGER_VERSION="v1.21.3"
KUBE_PROMETHEUS_STACK_VERSION="93.3.0"

# shellcheck disable=SC2034
SERVICES=(member-service event-service product-service order-service)
# shellcheck disable=SC2034
IMAGES=(member-service event-service product-service order-service taborapp-frontend)

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[opozorilo] %s\033[0m\n' "$*" >&2; }
die() { printf '\033[1;31m[napaka] %s\033[0m\n' "$*" >&2; exit 1; }

require_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || die "Manjka orodje '$tool'. Namestitev: glej taborapp-docs/namestitev.md"
  done
}

random_secret() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 16
  else
    head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
}

# Loads KEY=VALUE lines from an env file. If the file does not exist, it is generated with random
# secrets (the file is git-ignored). $1 = file, $2 = test user password to write on first creation.
load_or_create_env() {
  local file="$1" test_password="${2:-}"
  if [[ ! -f "$file" ]]; then
    log "Ustvarjam $file z naključnimi skrivnostmi (datoteka je v .gitignore)"
    {
      echo "# Samodejno ustvarjeno $(date +%F). NE dodajaj v git."
      echo "POSTGRES_ADMIN_PASSWORD=$(random_secret)"
      echo "MEMBER_DB_PASSWORD=$(random_secret)"
      echo "EVENT_DB_PASSWORD=$(random_secret)"
      echo "PRODUCT_DB_PASSWORD=$(random_secret)"
      echo "ORDER_DB_PASSWORD=$(random_secret)"
      echo "KEYCLOAK_DB_PASSWORD=$(random_secret)"
      echo "KEYCLOAK_ADMIN_PASSWORD=$(random_secret)"
      echo "KEYCLOAK_ADMIN_CLIENT_SECRET=$(random_secret)"
      echo "EVENT_SERVICE_CLIENT_SECRET=$(random_secret)"
      echo "TEST_USER_PASSWORD=${test_password:-$(random_secret)}"
      echo "GRAFANA_ADMIN_PASSWORD=$(random_secret)"
    } > "$file"
    chmod 600 "$file" 2>/dev/null || true
  fi
  set -a
  # shellcheck disable=SC1090
  source "$file"
  set +a
}

add_helm_repos() {
  helm repo add traefik https://traefik.github.io/charts >/dev/null
  helm repo add jetstack https://charts.jetstack.io >/dev/null
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
  helm repo update >/dev/null
}

install_gateway_api_crds() {
  log "Gateway API CRD-ji ($GATEWAY_API_VERSION)"
  kubectl apply --server-side -f \
    "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"
}

# install_traefik <values file> [additional helm arguments...]
install_traefik() {
  local values="$1"; shift
  log "Traefik (Gateway API provider), chart $TRAEFIK_CHART_VERSION"
  helm upgrade --install traefik traefik/traefik --version "$TRAEFIK_CHART_VERSION" \
    --namespace traefik --create-namespace -f "$values" "$@" --wait --timeout 5m
}

install_cert_manager() {
  log "cert-manager $CERT_MANAGER_VERSION (z vklopljeno podporo za Gateway API)"
  helm upgrade --install cert-manager jetstack/cert-manager --version "$CERT_MANAGER_VERSION" \
    --namespace cert-manager --create-namespace \
    --set crds.enabled=true --set config.gatewayAPI.enabled=true --wait --timeout 5m
}

# install_monitoring <grafana admin password>
install_monitoring() {
  local grafana_password="$1"
  log "kube-prometheus-stack $KUBE_PROMETHEUS_STACK_VERSION (Prometheus + Grafana)"
  helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
    --version "$KUBE_PROMETHEUS_STACK_VERSION" --namespace monitoring --create-namespace \
    -f helm/values/kube-prometheus-stack.yaml --set-string grafana.adminPassword="$grafana_password" \
    --wait --timeout 10m
  apply_dashboards
}

# Grafana's sidecar loads every ConfigMap labelled grafana_dashboard=1.
apply_dashboards() {
  log "Grafana plošča TaborApp"
  kubectl create configmap taborapp-dashboard --namespace monitoring \
    --from-file=taborapp-dashboard.json=grafana/taborapp-dashboard.json --dry-run=client -o yaml \
    | kubectl label --local -f - grafana_dashboard=1 -o yaml \
    | kubectl apply -f -
}

# deploy_app <namespace> <values file> [additional helm arguments...]
deploy_app() {
  local namespace="$1" values="$2"; shift 2
  log "Namestitev aplikacije v imenski prostor $namespace ($values)"
  helm dependency update helm/taborapp >/dev/null
  helm upgrade --install taborapp helm/taborapp --namespace "$namespace" -f "$values" "$@" \
    --wait --timeout 10m
}
