#!/usr/bin/env bash
# DEMO (requirement 11): a service loses its database -> readiness fails, the pod becomes NotReady
# and drops out of traffic, but it is NOT restarted (liveness has no external dependencies).
# Other services are unaffected.
set -euo pipefail
# shellcheck source=scripts/demo/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

SERVICE="${1:-product-service}"
DB="${SERVICE%-service}_db"
pods() { kubectl get pods -n "$NAMESPACE" -l "app.kubernetes.io/name=$SERVICE" \
  -o custom-columns=POD:.metadata.name,READY:.status.containerStatuses[0].ready,RESTARTS:.status.containerStatuses[0].restartCount; }

step "0) Začetno stanje: $SERVICE je Ready"
pods

step "1) Zaprem dostop do baze $DB (prepoved novih povezav + prekinitev obstoječih)"
admin_sql "ALTER DATABASE $DB ALLOW_CONNECTIONS false;"
admin_sql "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DB';" >/dev/null
pause

step "2) Čakam, da readinessProbe 2x zapored ne uspe (period 5 s)"
sleep 20
pods
echo "Odgovor /health/ready v podu:"
kubectl exec -n "$NAMESPACE" "deploy/$SERVICE" -- python -c \
  "import urllib.request,urllib.error
try: print(urllib.request.urlopen('http://localhost:8000/health/ready').read().decode())
except urllib.error.HTTPError as e: print(e.code, e.read().decode())"
echo "Odgovor /health/live (še vedno 200, zato ni ponovnih zagonov):"
kubectl exec -n "$NAMESPACE" "deploy/$SERVICE" -- python -c \
  "import urllib.request;print(urllib.request.urlopen('http://localhost:8000/health/live').read().decode())"

step "3) Pod je izpadel iz prometa (Service nima več naslovov); druge storitve delujejo"
kubectl get endpointslices -n "$NAMESPACE" -l "kubernetes.io/service-name=$SERVICE" \
  -o custom-columns=NAME:.metadata.name,READY:.endpoints[*].conditions.ready
api GET "/api/events?limit=1" "" | tail -1
pause

step "4) Povrnem dostop do baze -> pod se sam vrne v Ready, število ponovnih zagonov je nespremenjeno"
admin_sql "ALTER DATABASE $DB ALLOW_CONNECTIONS true;"
kubectl rollout status deploy "$SERVICE" -n "$NAMESPACE" --timeout=120s
pods
