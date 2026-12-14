#!/usr/bin/env bash
# Creates the Entra app registration that represents the AI gateway:
#   - identifier URI api://<appId>, v2 tokens
#   - app role  AIGateway.Invoke  (users + applications)  -> callers must hold it
#   - delegated scope user_impersonation, pre-authorized for Azure CLI (for testing with az login)
#   - assigns the role to the signed-in user so conformance tests can run
# Output: .env.entra with GATEWAY_APP_ID
# Requires: az login with rights to create app registrations (Application Developer or higher).
set -euo pipefail

APP_NAME="${GATEWAY_APP_NAME:-ai-gateway-$(date +%s)}"
ROLE_VALUE="${GATEWAY_INVOKE_ROLE:-AIGateway.Invoke}"
AZ_CLI_CLIENT_ID="04b07795-8ddb-461a-bbee-02f9e1bf7b46"
GRAPH="https://graph.microsoft.com/v1.0"

new_guid() { python3 -c 'import uuid; print(uuid.uuid4())'; }

echo ">> Creating app registration '$APP_NAME'"
APP_ID=$(az ad app create --display-name "$APP_NAME" --sign-in-audience AzureADMyOrg --query appId -o tsv)
OBJ_ID=$(az ad app show --id "$APP_ID" --query id -o tsv)
az ad app update --id "$APP_ID" --identifier-uris "api://$APP_ID"

ROLE_ID=$(new_guid)
SCOPE_ID=$(new_guid)

echo ">> Adding app role '$ROLE_VALUE' and scope 'user_impersonation'"
az rest --method PATCH --uri "$GRAPH/applications/$OBJ_ID" --headers "Content-Type=application/json" --body "{
  \"appRoles\": [{
    \"allowedMemberTypes\": [\"User\", \"Application\"],
    \"description\": \"Call models, tools and agents through the AI gateway\",
    \"displayName\": \"AI Gateway invoke\",
    \"id\": \"$ROLE_ID\",
    \"isEnabled\": true,
    \"value\": \"$ROLE_VALUE\"
  }],
  \"api\": {
    \"requestedAccessTokenVersion\": 2,
    \"oauth2PermissionScopes\": [{
      \"adminConsentDescription\": \"Call the AI gateway as the signed-in user\",
      \"adminConsentDisplayName\": \"Access AI gateway\",
      \"id\": \"$SCOPE_ID\",
      \"isEnabled\": true,
      \"type\": \"User\",
      \"userConsentDescription\": \"Call the AI gateway as you\",
      \"userConsentDisplayName\": \"Access AI gateway\",
      \"value\": \"user_impersonation\"
    }]
  }
}"

echo ">> Pre-authorizing Azure CLI (testing only - remove for production)"
az rest --method PATCH --uri "$GRAPH/applications/$OBJ_ID" --headers "Content-Type=application/json" --body "{
  \"api\": {
    \"preAuthorizedApplications\": [{ \"appId\": \"$AZ_CLI_CLIENT_ID\", \"delegatedPermissionIds\": [\"$SCOPE_ID\"] }]
  }
}"

echo ">> Creating service principal"
SP_ID=$(az ad sp create --id "$APP_ID" --query id -o tsv 2>/dev/null || az ad sp show --id "$APP_ID" --query id -o tsv)

echo ">> Assigning '$ROLE_VALUE' to the signed-in user (for conformance tests)"
USER_OID=$(az ad signed-in-user show --query id -o tsv)
az rest --method POST --uri "$GRAPH/servicePrincipals/$SP_ID/appRoleAssignedTo" --headers "Content-Type=application/json" \
  --body "{\"principalId\": \"$USER_OID\", \"resourceId\": \"$SP_ID\", \"appRoleId\": \"$ROLE_ID\"}" >/dev/null

cat > .env.entra <<EOF
GATEWAY_APP_ID=$APP_ID
GATEWAY_APP_OBJECT_ID=$OBJ_ID
GATEWAY_SP_ID=$SP_ID
GATEWAY_ROLE_ID=$ROLE_ID
GATEWAY_INVOKE_ROLE=$ROLE_VALUE
EOF
echo ">> Done. Wrote .env.entra (GATEWAY_APP_ID=$APP_ID)"
echo "   Note: role assignments can take a few minutes to appear in new tokens."
