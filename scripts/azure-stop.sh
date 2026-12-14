#!/usr/bin/env bash
# Stops the AKS cluster and the PostgreSQL server to save Azure credit. Data is kept.
# Note: Azure starts a stopped PostgreSQL Flexible Server automatically after 7 days.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_tools az
[[ -f azure.env ]] || die "Manjka azure.env - najprej zaženi azure-setup.sh."
# shellcheck disable=SC1091
source azure.env

log "Ustavljam AKS $AKS_NAME"
az aks stop --name "$AKS_NAME" --resource-group "$RESOURCE_GROUP" --output none || warn "AKS je verjetno že ustavljen."
log "Ustavljam PostgreSQL $PG_SERVER"
az postgres flexible-server stop --name "$PG_SERVER" --resource-group "$RESOURCE_GROUP" --output none \
  || warn "PostgreSQL je verjetno že ustavljen."
log "Ustavljeno. Ponovni zagon: scripts/azure-start.sh"
