# APIM AI Gateway Blueprint

A secure-by-default blueprint for using **Azure API Management (v2 tiers) as an enterprise AI gateway**, with **conformance tests** that prove the design holds in a real subscription.

> One governed front door for every model, MCP tool and agent: callers sign in with Entra ID, every request runs the same 7 policy steps, and APIM reaches private backends with its managed identity.

## Why this repo

| Existing assets | This blueprint |
| --- | --- |
| [AI gateway labs](https://github.com/Azure-Samples/ai-gateway) teach one feature at a time | One opinionated, production-shaped design |
| [AI Hub Gateway / Citadel](https://aka.ms/ai-hub-gateway) is a full landing-zone accelerator | Small enough to read in an hour and tailor per customer |
| Diagrams customers sign off | **Tests** that prove each design rule in the deployed environment |

## What you get (v1)

- **Infra (Bicep):** APIM Standard v2 / Premium v2, VNet integration, private Foundry with keys disabled, private DNS, optional private ingress and Content Safety, App Insights + Log Analytics.
- **Policy pipeline as fragments:** `1 Authenticate → 2 Authorize → 3 Limit → 4 Protect → 6 Route → 7 Observe` (step 5 cache on the roadmap).
- **Identity:** Entra app registration with an `AIGateway.Invoke` role; onboarding an app is one script.
- **Conformance tests:** runtime + configuration + observability checks mapped to the design rules.
- **CI:** Bicep build/lint, shellcheck and test collection on every push.

See [docs/architecture.md](docs/architecture.md) and [docs/design-rules.md](docs/design-rules.md).

## Quick start

```bash
az login
./scripts/setup-entra.sh
export RESOURCE_GROUP=rg-aigw-test LOCATION=uaenorth MODEL_NAME=<name> MODEL_VERSION=<version> MODEL_SKU=Standard
./scripts/deploy.sh
pip install -r tests/requirements.txt && cd tests && pytest -v
```

Full steps, variables and options: [docs/deploy.md](docs/deploy.md).

## Calling the gateway

```python
from azure.identity import DefaultAzureCredential, get_bearer_token_provider
from openai import AzureOpenAI

client = AzureOpenAI(
    azure_endpoint="https://<apim-name>.azure-api.net",
    azure_ad_token_provider=get_bearer_token_provider(DefaultAzureCredential(), "api://<GATEWAY_APP_ID>/.default"),
    api_version="2024-10-21",
)
print(client.chat.completions.create(model="chat-default", messages=[{"role": "user", "content": "Hello"}]).choices[0].message.content)
```

## Repository layout

```
infra/                Bicep: main + modules (apim, network, foundry, contentsafety, monitoring, ai api)
policies/fragments/   the 7 pipeline steps, one fragment each
policies/apis/        API policies composing the fragments (models; MCP and A2A profiles)
scripts/              setup-entra, deploy, add-app, destroy
tests/conformance/    runtime, config and observability tests
tests/load/           k6 load test
docs/                 architecture, design rules, deploy guide, roadmap
```

## Status

v1 covers **models**. MCP and A2A profiles are included as policies to apply manually; automated deployment and tests are planned for v1.1 ([roadmap](docs/roadmap.md)).
