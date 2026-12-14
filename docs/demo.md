# Demo: two agents, two models, one MCP server

The smallest setup that shows APIM governing **both sides** of an agent: what it thinks with (models) and what it acts with (tools).

```mermaid
flowchart LR
  subgraph Consumers
    MAF["MAF agent<br/>Container Apps<br/>user-assigned MI"]
    FA["Foundry agent<br/>consumer project<br/>project MI"]
  end
  subgraph APIM["APIM AI gateway"]
    M["/openai<br/>models API<br/>7-step pipeline"]
    MCP["/orders-mcp/mcp<br/>MCP server<br/>auth + rate limit"]
  end
  subgraph Backends
    F1["chat-default"]
    F2["chat-fast"]
    O["orders API<br/>(mock in APIM)"]
  end
  MAF -- Entra token --> M
  MAF -- Entra token --> MCP
  FA -- BYOM connection --> M
  FA -- MCP connection --> MCP
  M -- managed identity, private --> F1
  M --> F2
  MCP --> O
```

| | What it proves |
| --- | --- |
| **2 consumers** | Code-first (MAF) and managed (Foundry Agent Service) agents both work through one gateway, with no model keys and no direct Foundry access |
| **2 models** | Stable names, an allow-list per gateway, switching models without new credentials |
| **1 MCP server** | Tools get the same identity, limits and logging as models |

## Deploy

```bash
# 1. Gateway with a second model and the MCP server (ORDERS_MCP defaults to true)
export RESOURCE_GROUP=rg-aigw-demo LOCATION=uaenorth MODEL_SKU=Standard \
       MODEL_NAME=<model> MODEL_VERSION=<version> MODEL2_NAME=<smaller model> MODEL2_VERSION=<version>
./scripts/setup-entra.sh      # once per tenant
./scripts/deploy.sh

# 2. The two agents (needs PRIVATE_INGRESS=false; azd for the MCP project connection)
./scripts/deploy-demo.sh

# 3. Check, then run
pip install -r tests/requirements.txt -r demo/requirements.txt
cd tests && pytest demo -v && cd ..
./demo/run-demo.sh            # or ./demo/run-demo.sh 3 for one scene; NO_PAUSE=1 to run straight through
```

`deploy-demo.sh` creates a container registry, a Container Apps environment and the MAF agent (restricted to your public IP), a consumer Foundry account and project, the BYOM model connection, and the MCP connection. It grants the agent identity and the project identity the gateway's `AIGateway.Invoke` role. Allow a few minutes after it finishes for new role grants to show up in tokens.

## The five scenes (talk track)

1. **One front door.** Models and tools have one URL each, both on APIM. Apps sign in with Entra ID; there are no keys to leak or rotate.
2. **MAF agent.** It asks about an order: the model call goes to `/openai`, the tool call goes to the MCP server, and both carry the container app's managed identity token. Then the same agent switches to the second model with one field change.
3. **Foundry agent.** It lives in a project with **no model deployments**. Its model is `ai-gateway/<model>` (bring-your-own-model through APIM) and its tool is the same MCP server. Same governance, managed runtime.
4. **Guardrails.** The gateway refuses an MCP call without a token (401) and a model it doesn't publish (403). Calling Foundry directly fails because it is private and keyless.
5. **Who used what.** One query shows tokens by app, caller and model, for both agents, ready for chargeback.

## How each piece is secured

| Path | Caller identity | Gateway check | Backend auth |
| --- | --- | --- | --- |
| MAF agent → models | user-assigned MI, token for `api://<gateway-app>` | `ai-01-authenticate` (audience + role), allow-list, per-caller TPM and quota | APIM managed identity → Foundry (private endpoint) |
| MAF agent → MCP | same token | `ai-01-authenticate`, per-caller rate limit | mock (swap in a real API + managed identity) |
| Foundry agent → models | project MI via the `ai-gateway` ApiManagement connection (audience `api://<gateway-app>`) | same as above | same as above |
| Foundry agent → MCP | project MI via the `orders-mcp` remote-tool connection | same as above | same as above |

## If something doesn't work

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| MAF agent returns 401 from the gateway | role grant not in the token yet | wait 5–10 minutes, then restart the revision: `az containerapp revision restart` |
| MAF agent `/ask` times out from your laptop | your IP changed | rerun `CALLER_IP=<ip> ./scripts/deploy-demo.sh` |
| Foundry agent: 401 on the model | the connection's token audience is not `api://<gateway-app>` | in the Foundry portal, recreate the model connection: **Connections → Add → Model → Azure API Management**, base URL `<gateway>/openai`, **Managed Identity**, Audience `api://<GATEWAY_APP_ID>`, models `chat-default`, `chat-fast`, enable **Include deployment name in URL path**, API version `2024-10-21` |
| Foundry agent: tool call fails | MCP connection missing or wrong audience | recreate `orders-mcp` (remote tool, Project Managed Identity, audience `api://<GATEWAY_APP_ID>`) |
| MCP tool returns 401 but `tools/list` works | the backing orders API also validates the token, and the tool call did not carry it | remove `ai-01-authenticate` from `policies/apis/orders-api.xml` (the MCP server still enforces it) and redeploy |
| Scene 5 shows nothing | metrics delay, or custom-metric dimensions not enabled in App Insights | wait 5 minutes; enable **Custom metrics with dimensions** under App Insights → Usage and estimated costs |

## What to change for a customer

- Replace the orders mock with their API: set the API's `serviceUrl`, delete the `return-response` blocks in `orders-api.xml`, add `authentication-managed-identity` for the backend. The MCP server and its policy stay as they are.
- For existing MCP servers (not REST), use a passthrough MCP server (`mcpProperties.transportType: streamable`) with the same `mcp-server.xml` policy.
- Put the agents inside the VNet and turn on `PRIVATE_INGRESS` for production; the public demo path is only for showing it from a laptop.

## Verification status

The demo was built against Microsoft Learn as of December 2026 and the MAF agent was tested locally against a mock gateway (models + MCP + bearer token). Two settings are **unverified until you run it**: the `audience` metadata on the ApiManagement model connection (portal fallback above), and whether MCP tool calls forward the caller's token to the backing API. The demo tests catch both.
