#!/usr/bin/env bash
# Onboard an app or agent: grant its identity (managed identity or service principal)
# the gateway invoke role. Its Entra object id becomes its quota and chargeback key.
# Usage: ./scripts/add-app.sh <principal-object-id>
set -euo pipefail
cd "$(dirname "$0")/.."
PRINCIPAL_ID="${1:?usage: add-app.sh PRINCIPAL_OBJECT_ID (managed identity or service principal of the app)}"
set -a; source .env.entra; set +a

EXISTING=$(az rest --method GET \
  --uri "https://graph.microsoft.com/v1.0/servicePrincipals/$GATEWAY_SP_ID/appRoleAssignedTo?\$top=999" \
  --query "length(value[?principalId=='$PRINCIPAL_ID' && appRoleId=='$GATEWAY_ROLE_ID'])" -o tsv)
if [[ "$EXISTING" != "0" ]]; then
  echo "$PRINCIPAL_ID already holds $GATEWAY_INVOKE_ROLE."
  exit 0
fi

az rest --method POST \
  --uri "https://graph.microsoft.com/v1.0/servicePrincipals/$GATEWAY_SP_ID/appRoleAssignedTo" \
  --headers "Content-Type=application/json" \
  --body "{\"principalId\": \"$PRINCIPAL_ID\", \"resourceId\": \"$GATEWAY_SP_ID\", \"appRoleId\": \"$GATEWAY_ROLE_ID\"}" -o none

echo "Granted $GATEWAY_INVOKE_ROLE to $PRINCIPAL_ID."
echo "The app requests tokens for scope: api://$GATEWAY_APP_ID/.default"
