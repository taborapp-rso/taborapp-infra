#!/usr/bin/env bash
# Creates everything TaborApp needs in Azure and deploys the application. Idempotent: safe to re-run.
#
# Usage: scripts/azure-setup.sh [resource-group] [location]
#   defaults: taborapp-rg, westeurope
# Optional environment variables:
#   VERSION            image tag to build and deploy (default 1.0.0)
#   LETSENCRYPT_EMAIL  contact e-mail for Let's Encrypt (REQUIRED on the first run)
#   NODE_VM_SIZE       default Standard_B2ms     NODE_COUNT  default 2
#   DNS_LABEL          default taborapp-<6 characters derived from the subscription id>
#
# Resource names are stored in azure.env and secrets in secrets.prod.env (both git-ignored).
# Prerequisite: `az login` and the right subscription selected (`az account set -s ...`).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_tools az kubectl helm docker
az account show >/dev/null 2>&1 || die "Najprej zaženi 'az login'."

if [[ -f azure.env ]]; then
  set -a
  # shellcheck disable=SC1091
  source azure.env
  set +a
fi

RESOURCE_GROUP="${1:-${RESOURCE_GROUP:-taborapp-rg}}"
LOCATION="${2:-${LOCATION:-westeurope}}"
VERSION="${VERSION:-1.0.0}"
NODE_VM_SIZE="${NODE_VM_SIZE:-Standard_B2ms}"
NODE_COUNT="${NODE_COUNT:-2}"
# Globally unique names: a short suffix derived from the subscription id keeps re-runs stable.
SUFFIX="$(az account show --query id -o tsv | md5sum | cut -c1-6)"
ACR_NAME="${ACR_NAME:-taborappacr${SUFFIX}}"
AKS_NAME="${AKS_NAME:-taborapp-aks}"
PG_SERVER="${PG_SERVER:-taborapp-pg-${SUFFIX}}"
PG_ADMIN_USER="${PG_ADMIN_USER:-taboradmin}"
DNS_LABEL="${DNS_LABEL:-taborapp-${SUFFIX}}"
PIP_NAME="${PIP_NAME:-taborapp-ingress-ip}"
LETSENCRYPT_EMAIL="${LETSENCRYPT_EMAIL:-}"
[[ -n "$LETSENCRYPT_EMAIL" ]] || die "Nastavi LETSENCRYPT_EMAIL=tvoj@e-naslov (kontakt za Let's Encrypt)."

cat > azure.env <<EOF
# Names of the Azure resources of TaborApp (written by azure-setup.sh; git-ignored).
RESOURCE_GROUP=$RESOURCE_GROUP
LOCATION=$LOCATION
ACR_NAME=$ACR_NAME
AKS_NAME=$AKS_NAME
PG_SERVER=$PG_SERVER
PG_ADMIN_USER=$PG_ADMIN_USER
DNS_LABEL=$DNS_LABEL
PIP_NAME=$PIP_NAME
LETSENCRYPT_EMAIL=$LETSENCRYPT_EMAIL
EOF

load_or_create_env secrets.prod.env
HOSTNAME_PUBLIC="${DNS_LABEL}.${LOCATION}.cloudapp.azure.com"
PG_HOST="${PG_SERVER}.postgres.database.azure.com"

log "Skupina virov $RESOURCE_GROUP ($LOCATION)"
az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --output none

log "Azure Container Registry $ACR_NAME (Basic)"
az acr show --name "$ACR_NAME" --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null \
  || az acr create --name "$ACR_NAME" --resource-group "$RESOURCE_GROUP" --sku Basic --output none

log "AKS $AKS_NAME (Free tier, $NODE_COUNT x $NODE_VM_SIZE)"
if az aks show --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null; then
  az aks update --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --attach-acr "$ACR_NAME" --output none
else
  az aks create --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --tier free \
    --node-count "$NODE_COUNT" --node-vm-size "$NODE_VM_SIZE" --enable-managed-identity \
    --attach-acr "$ACR_NAME" --generate-ssh-keys --output none
fi
az aks get-credentials --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --overwrite-existing
NODE_RG="$(az aks show --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --query nodeResourceGroup -o tsv)"

log "Azure Database for PostgreSQL Flexible Server $PG_SERVER (Burstable B1ms)"
az postgres flexible-server show --name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null \
  || az postgres flexible-server create --name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" \
    --location "$LOCATION" --tier Burstable --sku-name Standard_B1ms --storage-size 32 --version 16 \
    --admin-user "$PG_ADMIN_USER" --admin-password "$POSTGRES_ADMIN_PASSWORD" \
    --public-access None --yes --output none
# TLS is mandatory (this is the default; set explicitly so it cannot be switched off by accident).
az postgres flexible-server parameter set --server-name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" \
  --name require_secure_transport --value on --output none

log "Dostop do baze samo z izhodnega naslova gruče AKS"
OUTBOUND_IP_ID="$(az aks show --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" \
  --query 'networkProfile.loadBalancerProfile.effectiveOutboundIPs[0].id' -o tsv)"
OUTBOUND_IP="$(az network public-ip show --ids "$OUTBOUND_IP_ID" --query ipAddress -o tsv)"
az postgres flexible-server firewall-rule create --server-name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" \
  --name aks-outbound --start-ip-address "$OUTBOUND_IP" --end-ip-address "$OUTBOUND_IP" --output none

log "Baze in uporabniki (vsak uporabnik ima dostop samo do svoje baze)"
DATABASES=(member event product order keycloak)
for name in "${DATABASES[@]}"; do
  az postgres flexible-server db create --server-name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" \
    --name "${name}_db" --output none
done
sql_for() { # <name> <password>  (passwords generated by this tooling are hexadecimal)
  cat <<SQL
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', '${1}_user', '${2}')
  WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '${1}_user') \gexec
ALTER ROLE ${1}_user WITH LOGIN PASSWORD '${2}';
GRANT ${1}_user TO CURRENT_USER;
ALTER DATABASE ${1}_db OWNER TO ${1}_user;
REVOKE ALL ON DATABASE ${1}_db FROM PUBLIC;
SQL
}
{
  sql_for member "$MEMBER_DB_PASSWORD"
  sql_for event "$EVENT_DB_PASSWORD"
  sql_for product "$PRODUCT_DB_PASSWORD"
  sql_for order "$ORDER_DB_PASSWORD"
  sql_for keycloak "$KEYCLOAK_DB_PASSWORD"
} | kubectl run "pg-init-$(date +%s)" --rm -i --restart=Never --image=postgres:17-alpine \
  --env "PGPASSWORD=$POSTGRES_ADMIN_PASSWORD" --command -- \
  psql "host=$PG_HOST port=5432 dbname=postgres user=$PG_ADMIN_USER sslmode=require" -v ON_ERROR_STOP=1 -f -

log "Statični javni IP z DNS oznako: $HOSTNAME_PUBLIC"
az network public-ip show --name "$PIP_NAME" --resource-group "$NODE_RG" --output none 2>/dev/null \
  || az network public-ip create --name "$PIP_NAME" --resource-group "$NODE_RG" --location "$LOCATION" \
    --sku Standard --allocation-method Static --dns-name "$DNS_LABEL" --output none

add_helm_repos
install_gateway_api_crds
install_traefik helm/values/traefik-aks.yaml \
  --set-string "service.annotations.service\.beta\.kubernetes\.io/azure-pip-name=$PIP_NAME"
install_cert_manager
install_monitoring "$GRAFANA_ADMIN_PASSWORD"

scripts/build-push.sh "$VERSION"
scripts/azure-deploy.sh "$VERSION"
