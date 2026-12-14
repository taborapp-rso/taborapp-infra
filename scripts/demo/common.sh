#!/usr/bin/env bash
# Shared helpers of the demo scripts. Source it, do not run it.
#
# Environment:
#   BASE_URL            public URL of the application (default http://127.0.0.1:8080 = kind)
#   NAMESPACE           Kubernetes namespace (default taborapp-dev; Azure: taborapp-prod)
#   TEST_USER_PASSWORD  password of the test users (default: from secrets.dev.env / secrets.prod.env)
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

NAMESPACE="${NAMESPACE:-taborapp-dev}"
# 127.0.0.1 instead of localhost: on Windows "localhost" tries IPv6 first and adds ~200 ms per request.
BASE_URL="${BASE_URL:-http://127.0.0.1:8080}"
if [[ -z "${TEST_USER_PASSWORD:-}" ]]; then
  env_file="secrets.dev.env"
  [[ "$NAMESPACE" == "taborapp-prod" ]] && env_file="secrets.prod.env"
  if [[ -f "$env_file" ]]; then
    TEST_USER_PASSWORD="$(grep '^TEST_USER_PASSWORD=' "$env_file" | cut -d= -f2-)"
  fi
fi
TEST_USER_PASSWORD="${TEST_USER_PASSWORD:-taborapp123}"

step() { printf '\n\033[1;36m--- %s\033[0m\n' "$*"; }
pause() { if [[ "${DEMO_PAUSE:-0}" == "1" ]]; then read -r -p "(Enter za nadaljevanje) "; fi; }

# token <username> -> access token (password grant; enabled for the public client for demos/tests)
token() {
  curl -fsS -X POST "$BASE_URL/auth/realms/taborapp/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=taborapp-frontend -d "username=$1" \
    --data-urlencode "password=$TEST_USER_PASSWORD" -d scope=openid \
    | sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p'
}

# first_id <json> -> id of the first element of "items"
first_id() { sed -n 's/.*"items":\[{"id":"\([^"]*\)".*/\1/p'; }

# api <method> <path> <token> [json body] -> prints body and "[HTTP code, seconds]"
api() {
  local method="$1" path="$2" tok="$3" body="${4:-}"
  local args=(-sS -X "$method" "$BASE_URL$path" -w '\n[HTTP %{http_code}, %{time_total}s]\n')
  [[ -n "$tok" ]] && args+=(-H "Authorization: Bearer $tok")
  [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" -d "$body")
  curl "${args[@]}"
}

# metric <deployment> <metric name prefix> -> matching lines of /metrics from one pod
metric() {
  kubectl exec -n "$NAMESPACE" "deploy/$1" -- python -c \
    "import urllib.request,sys;[print(l) for l in urllib.request.urlopen('http://localhost:8000/metrics').read().decode().splitlines() if l.startswith(sys.argv[1]) and 'bucket' not in l and '_created' not in l]" "$2"
}

# admin_sql <sql> -> runs SQL as the PostgreSQL administrator (kind: in the postgres pod; Azure: client pod)
admin_sql() {
  if kubectl get statefulset postgres -n "$NAMESPACE" >/dev/null 2>&1; then
    kubectl exec -n "$NAMESPACE" postgres-0 -- psql -U postgres -v ON_ERROR_STOP=1 -c "$1"
  else
    [[ -f azure.env && -f secrets.prod.env ]] || die "Manjka azure.env / secrets.prod.env."
    # shellcheck disable=SC1091
    source azure.env
    # shellcheck disable=SC1091
    source secrets.prod.env
    kubectl run "pg-admin-$(date +%s)" -n "$NAMESPACE" --rm -i --restart=Never --image=postgres:17-alpine \
      --env "PGPASSWORD=$POSTGRES_ADMIN_PASSWORD" --command -- psql \
      "host=${PG_SERVER}.postgres.database.azure.com dbname=postgres user=$PG_ADMIN_USER sslmode=require" \
      -v ON_ERROR_STOP=1 -c "$1"
  fi
}
