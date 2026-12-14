#!/usr/bin/env bash
# Deploys the two demo agents (consumers) on top of the gateway and onboards their identities.
#   Consumer 1: MAF agent on Azure Container Apps (user-assigned managed identity)
#   Consumer 2: Foundry agent in a consumer project
#     - model calls: BYOM connection with the PROJECT managed identity (the only managed-identity option for model connections)
#     - tool calls:  MCP connection with the AGENT identity (per agent; granted by demo/foundry_agent.py after creation)
# Prerequisites: scripts/setup-entra.sh and scripts/deploy.sh have run (.env.entra and .env exist),
# az CLI logged in, azd >= 1.20 with the AI extension (for the MCP project connection).
# Usage: ./scripts/deploy-demo.sh
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -f .env && -f .env.entra ]] || { echo "Run scripts/setup-entra.sh and scripts/deploy.sh first." >&2; exit 1; }
set -a; source .env; source .env.entra; set +a
: "${MCP_URL:?MCP_URL is empty: redeploy the gateway with ORDERS_MCP=true}"

if [[ "${PRIVATE_INGRESS:-false}" == "true" ]]; then
  echo "PRIVATE_INGRESS=true: the gateway has no public endpoint. The demo agents call it over the internet," >&2
  echo "so run the demo on a gateway with PRIVATE_INGRESS=false (or put the agents in the VNet)." >&2
  exit 1
fi

DEPLOYER_ID=$(az ad signed-in-user show --query id -o tsv)
CALLER_IP="${CALLER_IP:-$(curl -s --max-time 5 https://api.ipify.org || true)}"
if [[ -z "$CALLER_IP" ]]; then
  echo "!! Could not detect your public IP: the MAF agent endpoint will be open to the internet." >&2
  echo "   Set CALLER_IP=<your ip> to restrict it." >&2
fi

deploy_demo() { # $1 image  $2 port
  az deployment group create -g "$RESOURCE_GROUP" -n apim-ai-gateway-demo \
    -f infra/demo.bicep \
    -p apimGatewayUrl="$GATEWAY_BASE_URL" gatewayAppId="$GATEWAY_APP_ID" \
       modelDeployments="$MODEL_DEPLOYMENTS" mcpUrl="$MCP_URL" \
       logAnalyticsName="$LOG_ANALYTICS_NAME" deployerPrincipalId="$DEPLOYER_ID" \
       callerIp="$CALLER_IP" agentImage="$1" agentPort="$2" \
    --query properties.outputs -o json > .demo-outputs.json
}
out() { python3 -c "import json,sys;print(json.load(open('.demo-outputs.json'))[sys.argv[1]]['value'])" "$1"; }

echo ">> 1/5 Demo infrastructure (Container Apps, registry, consumer Foundry project)"
deploy_demo "mcr.microsoft.com/k8se/quickstart:latest" 80
ACR_NAME=$(out acrName); ACR_SERVER=$(out acrLoginServer)

echo ">> 2/5 Building the MAF agent image in $ACR_NAME"
az acr build -r "$ACR_NAME" -t maf-agent:v1 demo/maf-agent -o none

echo ">> 3/5 Rolling out the MAF agent"
deploy_demo "$ACR_SERVER/maf-agent:v1" 8080

echo ">> 4/5 Onboarding the MAF agent identity and the Foundry project identity to the gateway (invoke role)"
./scripts/add-app.sh "$(out agentIdentityPrincipalId)"
./scripts/add-app.sh "$(out projectPrincipalId)"

PROJECT_ENDPOINT=$(out projectEndpoint)
echo ">> 5/5 MCP connection for the Foundry project (agent identity -> gateway)"
if command -v azd >/dev/null 2>&1; then
  azd ai project set "$PROJECT_ENDPOINT"
  azd ai connection create orders-mcp \
    --kind remote-tool \
    --target "$MCP_URL" \
    --auth-type agentic-identity \
    --audience "api://$GATEWAY_APP_ID" || echo "   (connection may already exist - continuing)"
else
  echo "!! azd not found. Create the connection in the Foundry portal instead:" >&2
  echo "   Project > Connections > Add > Model Context Protocol: target $MCP_URL," >&2
  echo "   auth Microsoft Entra > Agent identity, audience api://$GATEWAY_APP_ID, name orders-mcp" >&2
fi

cat > .env.demo <<EOF
AGENT_URL=$(out agentUrl)
PROJECT_ENDPOINT=$PROJECT_ENDPOINT
MODEL_CONNECTION_NAME=$(out modelConnectionName)
MCP_CONNECTION_NAME=orders-mcp
AGENT_IDENTITY_PRINCIPAL_ID=$(out agentIdentityPrincipalId)
PROJECT_PRINCIPAL_ID=$(out projectPrincipalId)
EOF
echo ">> Wrote .env.demo"
echo
echo "Role assignments and app-role grants can take a few minutes to reach new tokens."
echo "Then run the demo:  ./demo/run-demo.sh"
