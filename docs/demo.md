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
3. **Foundry agent.** It lives in a project with **no model deployments**. Its model is `ai-gateway/<model>` (bring-your-own-model through APIM), called with the project identity. Its tool is the same MCP server, called with the agent's own identity. Same governance, managed runtime.
4. **Guardrails.** The gateway refuses an MCP call without a token (401) and a model it doesn't publish (403). Calling Foundry directly fails because it is private and keyless.
5. **Who used what.** Model tokens and MCP calls by caller identity. Attribution is exactly as granular as the identity on the token.

## How each piece is secured

| Path | Caller identity | Gateway check | Backend auth |
| --- | --- | --- | --- |
| MAF agent → models | user-assigned MI, token for `api://<gateway-app>` | `ai-01-authenticate` (audience + role), allow-list, per-caller TPM and quota | APIM managed identity → Foundry (private endpoint) |
| MAF agent → MCP | same token | `ai-01-authenticate`, per-caller rate limit | mock (swap in a real API + managed identity) |
| Foundry agent → models | **project** managed identity via the `ai-gateway` API Management connection (audience `api://<gateway-app>`). Model connections offer an API key or the project managed identity, not a per-agent identity | same as above | same as above |
| Foundry agent → MCP | **agent identity** via the `orders-mcp` remote-tool connection (`agentic-identity`). `foundry_agent.py` grants it the invoke role after creating the agent | same as above, plus an `MCP Calls` metric per caller | same as above |

**What scene 5 shows:** the MAF agent appears under its own identity for models and tools. The Foundry agent's model tokens appear under the **project** identity (shared by every agent in the project), while its tool calls appear under its **own agent identity**. If a customer needs per-agent model quotas for prompt agents, use one project per agent or a hosted agent (see [design-rules.md](design-rules.md#which-identity-reaches-the-gateway)).

## If something doesn't work

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| MAF agent returns 401 from the gateway | role grant not in the token yet | wait 5–10 minutes, then restart the revision: `az containerapp revision restart` |
| MAF agent `/ask` times out from your laptop | your IP changed | rerun `CALLER_IP=<ip> ./scripts/deploy-demo.sh` |
| Foundry agent: 401 on the model | the connection's token audience is not `api://<gateway-app>` | in the Foundry portal, recreate the model connection: **Connections → Add → Model → Azure API Management**, base URL `<gateway>/openai`, **Managed Identity**, Audience `api://<GATEWAY_APP_ID>`, models `chat-default`, `chat-fast`, enable **Include deployment name in URL path**, API version `2024-10-21` |
| Foundry agent: tool call fails with 401 | the agent identity has no invoke role yet, or the connection has the wrong audience | rerun `python demo/foundry_agent.py` (it grants the role and waits), or recreate `orders-mcp` (remote tool, agent identity, audience `api://<GATEWAY_APP_ID>`) |
| `add-app.sh` fails for the agent identity | your account can't create app role assignments on the gateway app | ask an owner of the gateway app (or an Application Administrator) to run it |
| Scene 5 shows nothing | metrics delay, or custom-metric dimensions not enabled in App Insights | wait 5 minutes; enable **Custom metrics with dimensions** under App Insights → Usage and estimated costs |

## What to change for a customer

- Replace the orders mock with their API: set the API's `serviceUrl`, delete the `return-response` blocks in `orders-api.xml`, add `authentication-managed-identity` for the backend. The MCP server and its policy stay as they are.
- For existing MCP servers (not REST), use a passthrough MCP server (`mcpProperties.transportType: streamable`) with the same `mcp-server.xml` policy.
- Put the agents inside the VNet and turn on `PRIVATE_INGRESS` for production; the public demo path is only for showing it from a laptop.

## Verification status

The demo was checked against Microsoft Learn in December 2026, and the MAF agent was tested locally against a mock gateway (models + MCP + bearer token). Confirmed in the docs: model connections authenticate with an API key or the project managed identity; MCP connections support agent identity; agent identities can hold app roles; APIM forwards request headers to MCP tool invocations. One setting stays **unverified until you run it**: the `audience` metadata on the API Management model connection created from Bicep (portal fallback above). The demo tests catch it.
