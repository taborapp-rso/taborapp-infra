#!/usr/bin/env bash
# Builds all five images and pushes them to Azure Container Registry.
#
# Usage: scripts/build-push.sh <version>      e.g. scripts/build-push.sh 1.0.1
# The registry name comes from azure.env (ACR_NAME) or the ACR_NAME environment variable.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

VERSION="${1:?Uporaba: build-push.sh <različica, npr. 1.0.0>}"
require_tools az docker
if [[ -z "${ACR_NAME:-}" && -f azure.env ]]; then
  # shellcheck disable=SC1091
  source azure.env
fi
[[ -n "${ACR_NAME:-}" ]] || die "ACR_NAME ni nastavljen (zaženi azure-setup.sh ali nastavi ACR_NAME)."
REGISTRY="${ACR_NAME}.azurecr.io"

log "Prijava v $REGISTRY"
az acr login --name "$ACR_NAME"

for image in "${IMAGES[@]}"; do
  log "Gradim in potiskam $REGISTRY/$image:$VERSION"
  docker build --platform linux/amd64 -t "$REGISTRY/$image:$VERSION" "../$image"
  docker push "$REGISTRY/$image:$VERSION"
done
log "Slike z oznako $VERSION so v $REGISTRY"
