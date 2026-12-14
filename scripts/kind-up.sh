#!/usr/bin/env bash
# Local Kubernetes environment: creates a kind cluster and installs everything into it.
# Result: http://localhost:8080 (Traefik + Gateway API), Grafana via scripts/grafana.sh.
#
# Usage: scripts/kind-up.sh            full installation
#        SKIP_MONITORING=1 scripts/kind-up.sh   without Prometheus/Grafana (less memory)
#        SKIP_BUILD=1 scripts/kind-up.sh        reuse already built images
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CLUSTER="taborapp"
NAMESPACE="taborapp-dev"
TAG="dev"
SKIP_MONITORING="${SKIP_MONITORING:-0}"
SKIP_BUILD="${SKIP_BUILD:-0}"

require_tools docker kind kubectl helm

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  log "Gruča kind '$CLUSTER' že obstaja"
else
  log "Ustvarjam gručo kind '$CLUSTER'"
  kind create cluster --name "$CLUSTER" --config scripts/kind-config.yaml
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

if [[ "$SKIP_BUILD" != "1" ]]; then
  for image in "${IMAGES[@]}"; do
    log "Gradim sliko $image:$TAG"
    docker build -q -t "$image:$TAG" "../$image"
  done
fi
log "Nalagam slike v gručo"
for image in "${IMAGES[@]}"; do
  kind load docker-image "$image:$TAG" --name "$CLUSTER"
done

add_helm_repos
install_gateway_api_crds
install_traefik helm/values/traefik-kind.yaml

# Secrets for the local cluster are generated once into a git-ignored file.
load_or_create_env secrets.dev.env taborapp123
export DB_HOST=postgres DB_SSL=disable

EXTRA_ARGS=()
if [[ "$SKIP_MONITORING" == "1" ]]; then
  warn "Preskakujem kube-prometheus-stack; ServiceMonitor viri ne bodo ustvarjeni."
  for service in "${SERVICES[@]}"; do EXTRA_ARGS+=(--set "$service.serviceMonitor.enabled=false"); done
else
  install_monitoring "$GRAFANA_ADMIN_PASSWORD"
fi

scripts/create-secrets.sh "$NAMESPACE"

log "PostgreSQL za razvoj (ločena baza in uporabnik za vsako storitev)"
helm upgrade --install postgres helm/postgres-dev --namespace "$NAMESPACE" --wait --timeout 5m

deploy_app "$NAMESPACE" helm/taborapp/values-dev.yaml "${EXTRA_ARGS[@]}"
# The image tag is always "dev", so make sure the pods run the freshly loaded images.
kubectl rollout restart deployment -n "$NAMESPACE" "${SERVICES[@]}" frontend >/dev/null
kubectl rollout status deployment -n "$NAMESPACE" "${SERVICES[@]}" frontend --timeout=180s

log "Končano"
cat <<EOF
Aplikacija:   http://localhost:8080
Swagger UI:   http://localhost:8080/api/members/docs  (tudi /api/events, /api/products, /api/orders)
Testni uporabniki (geslo: TEST_USER_PASSWORD v secrets.dev.env, privzeto taborapp123):
              admin@taborapp.test, clan@taborapp.test, novi@taborapp.test
Grafana:      scripts/grafana.sh   (http://localhost:3000, uporabnik admin, geslo GRAFANA_ADMIN_PASSWORD)
Stanje:       kubectl get pods -n $NAMESPACE
Odstranitev:  scripts/kind-down.sh
EOF
