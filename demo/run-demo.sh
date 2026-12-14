#!/usr/bin/env bash
# Five-scene demo: two agents, two models, one MCP server - all through the AI gateway.
# Prerequisites: scripts/deploy.sh and scripts/deploy-demo.sh, pip install -r demo/requirements.txt
# Usage: ./demo/run-demo.sh [scene-number]
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; source .env; source .env.entra; source .env.demo; set +a

IFS=',' read -r MODEL_A MODEL_B <<< "$MODEL_DEPLOYMENTS"
MODEL_B="${MODEL_B:-$MODEL_A}"
title() { printf '\n\033[1;34m== %s ==\033[0m\n' "$1"; }
pause() { [[ -n "${NO_PAUSE:-}" ]] || read -r -p "   (enter to continue) " _; }
ask_maf() { curl -s -X POST "$AGENT_URL/ask" -H 'Content-Type: application/json' -d "$1"; echo; }

scene1() {
  title "Scene 1 - The gateway: one front door for models and tools"
  echo "Models published (stable names): $MODEL_DEPLOYMENTS"
  echo "Model API:   $GATEWAY_URL"
  echo "MCP server:  $MCP_URL"
  echo "Callers authenticate with Entra ID (api://$GATEWAY_APP_ID, role $GATEWAY_INVOKE_ROLE). No keys anywhere."
}

scene2() {
  title "Scene 2 - MAF agent on Container Apps (managed identity -> gateway)"
  echo "> model $MODEL_A + orders MCP tool"
  ask_maf '{"question":"Where is order ORD-1001?"}'
  pause
  echo "> same agent, second model $MODEL_B (one line change for the app, policy decides what is allowed)"
  ask_maf "{\"question\":\"List my recent orders.\",\"model\":\"$MODEL_B\"}"
}

scene3() {
  title "Scene 3 - Foundry agent (Agent Service) with the gateway as its model AND tool source"
  python3 demo/foundry_agent.py "Where is order ORD-1002 and when will it arrive?"
}

scene4() {
  title "Scene 4 - Guardrails: what the gateway refuses"
  local token code
  token=$(az account get-access-token --scope "api://$GATEWAY_APP_ID/.default" --query accessToken -o tsv)
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$MCP_URL" -H 'Content-Type: application/json' \
    -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}')
  echo "MCP call without a token                 -> HTTP $code (expect 401)"
  code=$(curl -s -o /dev/null -w '%{http_code}' -X POST \
    "$GATEWAY_URL/deployments/not-published/chat/completions?api-version=2024-10-21" \
    -H "Authorization: Bearer $token" -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"hi"}]}')
  echo "Model that is not published on the gateway -> HTTP $code (expect 403)"
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 -X POST \
    "${FOUNDRY_ENDPOINT}openai/deployments/$MODEL_A/chat/completions?api-version=2024-10-21" \
    -H 'Content-Type: application/json' -d '{"messages":[{"role":"user","content":"hi"}]}' || true)
  echo "Calling Foundry directly, bypassing APIM   -> HTTP $code (expect 403 / 000: private or keyless)"
}

scene5() {
  title "Scene 5 - Who used what: attribution follows the identity on the token"
  echo "Metrics can take 3-5 minutes to appear."
  echo
  echo "Model tokens by caller (MAF agent = its managed identity; Foundry agent = the PROJECT identity):"
  az monitor app-insights query --app "$APPINSIGHTS_APP_ID" --analytics-query '
customMetrics
| where timestamp > ago(1h) and name == "Total Tokens"
| extend Caller = tostring(customDimensions["Caller"]), Model = tostring(customDimensions["Model"])
| summarize Tokens = sum(valueSum), Calls = sum(valueCount) by Caller, Model
| order by Tokens desc' --query 'tables[0].rows' -o table || echo "(query failed - check APPINSIGHTS_APP_ID and your access)"
  echo
  echo "MCP tool calls by caller (Foundry agent = its own AGENT identity):"
  az monitor app-insights query --app "$APPINSIGHTS_APP_ID" --analytics-query '
customMetrics
| where timestamp > ago(1h) and name == "MCP Calls"
| extend Caller = tostring(customDimensions["Caller"])
| summarize Calls = sum(valueCount) by Caller
| order by Calls desc' --query 'tables[0].rows' -o table || true
  echo
  echo "MAF agent identity:      $AGENT_IDENTITY_PRINCIPAL_ID"
  echo "Foundry project identity: $PROJECT_PRINCIPAL_ID  (model calls of every agent in the project)"
  echo "Foundry agent identity:   printed by scene 3     (tool calls of that one agent)"
}

if [[ $# -gt 0 ]]; then "scene$1"; exit; fi
for s in 1 2 3 4 5; do "scene$s"; [[ $s -lt 5 ]] && pause; done
