#!/usr/bin/env bash
# Creates the Kubernetes Secrets (and the Keycloak realm ConfigMap) the Helm charts refer to.
# Nothing secret is stored in the repository: values are read from environment variables
# (see secrets.example.env). Idempotent - run it again after changing a value.
#
# Usage: scripts/create-secrets.sh <namespace>
# Required variables:
#   DB_HOST                       host of PostgreSQL ("postgres" in kind, *.postgres.database.azure.com in Azure)
#   DB_SSL                        "require" (Azure) or "disable" (kind)
#   MEMBER_DB_PASSWORD EVENT_DB_PASSWORD PRODUCT_DB_PASSWORD ORDER_DB_PASSWORD KEYCLOAK_DB_PASSWORD
#   KEYCLOAK_ADMIN_PASSWORD       password of the Keycloak "admin" console user
#   KEYCLOAK_ADMIN_CLIENT_SECRET  secret of client member-service-admin
#   EVENT_SERVICE_CLIENT_SECRET   secret of client event-service
#   TEST_USER_PASSWORD            password of the three test users in the imported realm
# Optional:
#   POSTGRES_ADMIN_PASSWORD       only for the in-cluster dev PostgreSQL (postgres-dev chart)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

NAMESPACE="${1:?Uporaba: create-secrets.sh <namespace>}"
require_tools kubectl

for var in DB_HOST DB_SSL MEMBER_DB_PASSWORD EVENT_DB_PASSWORD PRODUCT_DB_PASSWORD ORDER_DB_PASSWORD \
  KEYCLOAK_DB_PASSWORD KEYCLOAK_ADMIN_PASSWORD KEYCLOAK_ADMIN_CLIENT_SECRET EVENT_SERVICE_CLIENT_SECRET \
  TEST_USER_PASSWORD; do
  [[ -n "${!var:-}" ]] || die "Okoljska spremenljivka $var ni nastavljena (glej secrets.example.env)."
done

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# asyncpg takes the TLS mode from the "ssl" query parameter.
db_url() { # <user> <password> <database>
  local suffix=""
  [[ "$DB_SSL" == "disable" ]] || suffix="?ssl=${DB_SSL}"
  printf 'postgresql+asyncpg://%s:%s@%s:5432/%s%s' "$1" "$2" "$DB_HOST" "$3" "$suffix"
}

apply_secret() { # <name> KEY=VALUE...
  local name="$1"; shift
  local args=()
  local pair
  for pair in "$@"; do args+=("--from-literal=$pair"); done
  kubectl create secret generic "$name" --namespace "$NAMESPACE" "${args[@]}" --dry-run=client -o yaml \
    | kubectl apply -f - >/dev/null
  echo "secret/$name"
}

log "Skrivnosti v imenskem prostoru $NAMESPACE"
# Each service gets ONLY the credentials of its own database (database-per-service).
apply_secret member-service-secrets \
  "DATABASE_URL=$(db_url member_user "$MEMBER_DB_PASSWORD" member_db)" \
  "KEYCLOAK_ADMIN_CLIENT_SECRET=$KEYCLOAK_ADMIN_CLIENT_SECRET"
apply_secret event-service-secrets \
  "DATABASE_URL=$(db_url event_user "$EVENT_DB_PASSWORD" event_db)" \
  "SERVICE_CLIENT_SECRET=$EVENT_SERVICE_CLIENT_SECRET"
apply_secret product-service-secrets \
  "DATABASE_URL=$(db_url product_user "$PRODUCT_DB_PASSWORD" product_db)"
apply_secret order-service-secrets \
  "DATABASE_URL=$(db_url order_user "$ORDER_DB_PASSWORD" order_db)"
apply_secret keycloak-secrets \
  "KC_DB_PASSWORD=$KEYCLOAK_DB_PASSWORD" \
  "KC_BOOTSTRAP_ADMIN_PASSWORD=$KEYCLOAK_ADMIN_PASSWORD" \
  "KC_MEMBER_ADMIN_CLIENT_SECRET=$KEYCLOAK_ADMIN_CLIENT_SECRET" \
  "KC_EVENT_SERVICE_CLIENT_SECRET=$EVENT_SERVICE_CLIENT_SECRET" \
  "KC_TEST_USER_PASSWORD=$TEST_USER_PASSWORD"

if [[ -n "${POSTGRES_ADMIN_PASSWORD:-}" ]]; then
  apply_secret postgres-dev-secrets \
    "POSTGRES_PASSWORD=$POSTGRES_ADMIN_PASSWORD" \
    "MEMBER_DB_PASSWORD=$MEMBER_DB_PASSWORD" \
    "EVENT_DB_PASSWORD=$EVENT_DB_PASSWORD" \
    "PRODUCT_DB_PASSWORD=$PRODUCT_DB_PASSWORD" \
    "ORDER_DB_PASSWORD=$ORDER_DB_PASSWORD" \
    "KEYCLOAK_DB_PASSWORD=$KEYCLOAK_DB_PASSWORD"
fi

# The realm export contains only ${...} placeholders; Keycloak fills them from keycloak-secrets.
kubectl create configmap keycloak-realm --namespace "$NAMESPACE" \
  --from-file=realm-taborapp.json=keycloak/realm-taborapp.json --dry-run=client -o yaml \
  | kubectl apply -f - >/dev/null
echo "configmap/keycloak-realm"
