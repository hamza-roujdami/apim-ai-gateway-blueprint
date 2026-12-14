#!/usr/bin/env bash
# Deploys the blueprint and writes .env for the conformance tests.
# Usage:
#   export RESOURCE_GROUP=rg-aigw-dev LOCATION=uaenorth MODEL_NAME=<model> MODEL_VERSION=<version> PUBLISHER_EMAIL=you@contoso.com
#   ./scripts/setup-entra.sh   # once
#   ./scripts/deploy.sh
set -euo pipefail
cd "$(dirname "$0")/.."

: "${RESOURCE_GROUP:?set RESOURCE_GROUP}"
: "${LOCATION:?set LOCATION (e.g. uaenorth)}"
: "${MODEL_NAME:?set MODEL_NAME - see: az cognitiveservices model list -l \$LOCATION -o table}"
: "${MODEL_VERSION:?set MODEL_VERSION}"

if [[ -f .env.entra ]]; then set -a; source .env.entra; set +a; fi
: "${GATEWAY_APP_ID:?run ./scripts/setup-entra.sh first (or export GATEWAY_APP_ID)}"

export APIM_SKU="${APIM_SKU:-StandardV2}"
export PRIVATE_BACKENDS="${PRIVATE_BACKENDS:-true}"
export PRIVATE_INGRESS="${PRIVATE_INGRESS:-false}"

if [[ "$APIM_SKU" == "BasicV2" && "$PRIVATE_BACKENDS" == "true" ]]; then
  echo "BasicV2 has no VNet integration: set PRIVATE_BACKENDS=false or use StandardV2/PremiumV2" >&2
  exit 1
fi

echo ">> Resource group $RESOURCE_GROUP ($LOCATION)"
az group create -n "$RESOURCE_GROUP" -l "$LOCATION" -o none

echo ">> Deploying (APIM v2 provisioning takes several minutes)"
az deployment group create \
  -g "$RESOURCE_GROUP" -n apim-ai-gateway \
  -f infra/main.bicep -p infra/main.bicepparam \
  --query properties.outputs -o json > .deploy-outputs.json

python3 scripts/write_env.py .deploy-outputs.json "$RESOURCE_GROUP" > .env
echo ">> Wrote .env"

if [[ "$PRIVATE_INGRESS" == "true" ]]; then
  APIM_ID=$(python3 -c 'import json;print(json.load(open(".deploy-outputs.json"))["apimId"]["value"])')
  echo ">> Disabling APIM public network access (private endpoint now exists)"
  az resource update --ids "$APIM_ID" --set properties.publicNetworkAccess=Disabled -o none
  echo "   Runtime tests must now run from inside the VNet (or a peered network)."
fi

echo ">> Next: pip install -r tests/requirements.txt && (cd tests && pytest conformance -v)"
echo ">> Demo agents (optional): ./scripts/deploy-demo.sh  - see docs/demo.md"
