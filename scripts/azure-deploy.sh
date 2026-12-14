#!/usr/bin/env bash
# Deploys (or upgrades) TaborApp on AKS with values-prod.yaml. Called by azure-setup.sh; run it
# yourself after pushing a new image version or changing Helm values.
#
# Usage: scripts/azure-deploy.sh <version>
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

VERSION="${1:?Uporaba: azure-deploy.sh <različica slik, npr. 1.0.0>}"
NAMESPACE="taborapp-prod"
require_tools az kubectl helm
[[ -f azure.env && -f secrets.prod.env ]] || die "Manjka azure.env ali secrets.prod.env - najprej zaženi azure-setup.sh."
set -a
# shellcheck disable=SC1091
source azure.env
# shellcheck disable=SC1091
source secrets.prod.env
set +a

az aks get-credentials --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --overwrite-existing >/dev/null
HOSTNAME_PUBLIC="${DNS_LABEL}.${LOCATION}.cloudapp.azure.com"
PG_HOST="${PG_SERVER}.postgres.database.azure.com"

DB_HOST="$PG_HOST" DB_SSL=require POSTGRES_ADMIN_PASSWORD="" scripts/create-secrets.sh "$NAMESPACE"

deploy_app "$NAMESPACE" helm/taborapp/values-prod.yaml \
  --set-string "global.publicUrl=https://${HOSTNAME_PUBLIC}" \
  --set-string "global.hostname=${HOSTNAME_PUBLIC}" \
  --set-string "global.imageRegistry=${ACR_NAME}.azurecr.io/" \
  --set-string "global.imageTag=${VERSION}" \
  --set-string "tls.email=${LETSENCRYPT_EMAIL}" \
  --set-string "keycloak.database.url=jdbc:postgresql://${PG_HOST}:5432/keycloak_db?sslmode=require"

log "Končano"
cat <<EOF
Aplikacija:   https://${HOSTNAME_PUBLIC}
              (certifikat Let's Encrypt je izdan v 1-3 minutah: kubectl get certificate -n $NAMESPACE)
Testni uporabniki: admin@taborapp.test, clan@taborapp.test, novi@taborapp.test
              geslo = TEST_USER_PASSWORD v secrets.prod.env
Grafana:      scripts/grafana.sh  (geslo GRAFANA_ADMIN_PASSWORD v secrets.prod.env)
Varčevanje:   scripts/azure-stop.sh / scripts/azure-start.sh
EOF
