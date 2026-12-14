#!/usr/bin/env bash
# Starts the PostgreSQL server and the AKS cluster again (the database first, so pods become ready).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_tools az kubectl
[[ -f azure.env ]] || die "Manjka azure.env - najprej zaženi azure-setup.sh."
# shellcheck disable=SC1091
source azure.env

log "Zaganjam PostgreSQL $PG_SERVER"
az postgres flexible-server start --name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" --output none \
  || warn "PostgreSQL verjetno že teče."
log "Zaganjam AKS $AKS_NAME (nekaj minut)"
az aks start --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --output none || warn "AKS verjetno že teče."
az aks get-credentials --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --overwrite-existing >/dev/null
kubectl get pods -n taborapp-prod
log "Aplikacija: https://${DNS_LABEL}.${LOCATION}.cloudapp.azure.com"
