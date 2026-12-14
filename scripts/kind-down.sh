#!/usr/bin/env bash
# Deletes the local kind cluster (all data in it is lost).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_tools kind
kind delete cluster --name taborapp
