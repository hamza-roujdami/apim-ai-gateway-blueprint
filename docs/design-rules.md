# Design rules and how they are proven

Every rule on the whiteboard maps to something the blueprint deploys and a test that proves it.

| # | Design rule | Enforced by | Proven by |
| --- | --- | --- | --- |
| 1 | Apps never hold model keys; backends accept only APIM | Foundry `disableLocalAuth`, public access off, APIM identity has the only role | `test_foundry_keys_disabled`, `test_foundry_public_access_disabled_when_private`, `test_rule_backend_rejects_direct_calls` |
| 2 | Entra ID for every caller; one identity per app = per-app quota and chargeback | Step 1 fragment, `subscriptionRequired=false`, quota keyed on `oid` | `test_rule_no_token_is_rejected`, `test_rule_token_for_another_audience_is_rejected`, `test_models_api_requires_no_subscription_key` |
| 3 | Private by default | VNet integration, private endpoints, optional private ingress | `test_apim_vnet_integrated_when_private`, `test_apim_public_access_disabled_when_private_ingress` |
| 4 | Stable model names, so models change without app releases | Deployment named `chat-default`, Step 2 allow-list | `test_rule_unpublished_model_is_blocked` |
| 5 | Log prompts only where approved | Global diagnostics log 0 payload bytes | `test_no_payload_logging_at_global_scope` |
| 6 | Everything in IaC | Bicep + scripts, CI builds on every push | `.github/workflows/validate.yml` |
| 7 | Load test through the gateway; alert on 429s, latency, spend | Token metrics to App Insights, k6 script | `test_token_metrics_arrive_with_caller_dimension`, `tests/load/k6-chat.js` |
| 8 | Attribution follows the identity on the token: quotas and chargeback are only as granular as the caller identity | Quotas and metrics keyed on the token's `oid`, never on headers | `test_token_metrics_arrive_with_caller_dimension`; demo scene 5 |
| 9 | Two instances behind Front Door for regional failover | Not in v1 | Roadmap |

Plus token limits: `test_rule_token_limit_returns_429` (opt-in, deploy with a low `TPM_PER_CALLER`).

## Which identity reaches the gateway

| Consumer | Model calls | Tool calls (MCP) | Granularity of quotas and chargeback |
| --- | --- | --- | --- |
| App or MAF agent on ACA / AKS / App Service | its managed identity | its managed identity | per app |
| Foundry prompt agent | **project** managed identity (BYOM connection: API key or project managed identity only) | **agent identity** (`agentic-identity` connection) or project managed identity | models: per project; tools: per agent |
| Foundry hosted agent (your code) | agent identity (the token service issues agent-identity tokens; the project identity isn't available to hosted-agent code) | agent identity | per agent |

When a customer needs per-agent quotas on model calls for prompt agents, use one Foundry project per agent (or per team, if that's the chargeback unit), or a hosted agent. Never key quotas on a header such as `x-agent-name`: callers can set any header.

Every new Foundry agent gets its own Entra agent identity with no permissions. Grant it the gateway's invoke app role (`scripts/add-app.sh <principal-id>`); agent identities can hold app roles that allow the `Application` member type.
