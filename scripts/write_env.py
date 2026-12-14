"""Turn deployment outputs into a .env file for the conformance tests."""
import json
import sys

outputs = json.load(open(sys.argv[1]))
rg = sys.argv[2]


def v(key):
    return outputs[key]["value"]


lines = {
    "RESOURCE_GROUP": rg,
    "APIM_NAME": v("apimName"),
    "GATEWAY_URL": v("gatewayUrl"),
    "GATEWAY_BASE_URL": v("gatewayBaseUrl"),
    "MODEL_DEPLOYMENT_NAME": v("modelDeploymentName"),
    "MODEL_DEPLOYMENTS": v("modelDeployments"),
    "MCP_URL": v("mcpUrl"),
    "LOG_ANALYTICS_NAME": v("logAnalyticsName"),
    "FOUNDRY_NAME": v("foundryName"),
    "FOUNDRY_ENDPOINT": v("foundryEndpoint"),
    "APPINSIGHTS_APP_ID": v("appInsightsAppId"),
    "PRIVATE_BACKENDS": str(v("privateBackends")).lower(),
    "PRIVATE_INGRESS": str(v("privateIngress")).lower(),
}
for k, val in lines.items():
    print(f"{k}={val}")
