#!/usr/bin/env bash
# Deletes the resource group and (optionally) the gateway app registration.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${RESOURCE_GROUP:?set RESOURCE_GROUP}"
read -r -p "Delete resource group $RESOURCE_GROUP and everything in it? [y/N] " ok
[[ "$ok" == "y" ]] || exit 0
az group delete -n "$RESOURCE_GROUP" --yes --no-wait
echo "Deleting $RESOURCE_GROUP (background). Purge soft-deleted APIM/Cognitive Services if you reuse names:"
echo "  az apim deletedservice list -o table"
echo "  az cognitiveservices account list-deleted -o table"
if [[ -f .env.entra ]]; then
  read -r -p "Also delete the gateway app registration? [y/N] " ok2
  if [[ "$ok2" == "y" ]]; then
    set -a; source .env.entra; set +a
    az ad app delete --id "$GATEWAY_APP_ID" && rm -f .env.entra
  fi
fi
