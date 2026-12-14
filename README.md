# APIM AI Gateway Blueprint

**Turn Azure API Management into the governed front door for every model, MCP tool and agent your teams build — and prove it's secure in your own subscription.**

This blueprint deploys APIM (v2 tiers) as an enterprise AI gateway, secure by default:

- **No keys, anywhere.** Apps and agents sign in with Entra ID; APIM reaches private Foundry backends with its own managed identity.
- **One policy pipeline for everything.** Every request is authenticated, checked against an allow-list, limited per caller, optionally screened by Content Safety, routed with failover, and measured.
- **Proof, not promises.** Conformance tests run against the deployed gateway and check it against the design rules.
- **Ready to show.** A demo kit with a MAF agent and a Foundry agent using the gateway for both models and tools.

## Architecture

![Enterprise AI gateway on Azure API Management](docs/images/architecture.svg)

## What you get (v1.1)

- **Infra (Bicep):** APIM Standard v2 / Premium v2, VNet integration, private Foundry with keys disabled, private DNS, optional private ingress and Content Safety, App Insights + Log Analytics.
- **Policy pipeline as fragments:** `1 Authenticate → 2 Authorize → 3 Limit → 4 Protect → 6 Route → 7 Observe` (step 5 cache on the roadmap).
- **Backends:** two models behind stable names in a pool with circuit breakers, plus an **MCP server** (sample orders API exposed as MCP tools) governed by the same identity and limits.
- **Identity:** Entra app registration with an `AIGateway.Invoke` role; onboarding an app is one script.
- **Conformance tests:** runtime + configuration + observability checks mapped to the design rules.
- **Demo kit:** a MAF agent on Container Apps and a Foundry agent, both using the gateway for models *and* tools, with a five-scene script.
- **CI:** Bicep build/lint, shellcheck and test collection on every push.

See [docs/architecture.md](docs/architecture.md) and [docs/design-rules.md](docs/design-rules.md).

## Quick start

Everything in one command (Entra setup, gateway, demo agents, tests):

```bash
az login && az account set -s "<subscription>"
RESOURCE_GROUP=rg-aigw-demo LOCATION=uaenorth ./scripts/up.sh
```

Or step by step:

```bash
az login
./scripts/setup-entra.sh
export RESOURCE_GROUP=rg-aigw-test LOCATION=uaenorth MODEL_NAME=<name> MODEL_VERSION=<version> MODEL_SKU=Standard
./scripts/deploy.sh
pip install -r tests/requirements.txt && cd tests && pytest -v
```

Full steps, variables and options: [docs/deploy.md](docs/deploy.md).

## Demo: two agents, two models, one MCP server

```bash
export MODEL2_NAME=<smaller model> MODEL2_VERSION=<version>   # before ./scripts/deploy.sh
./scripts/deploy-demo.sh
pip install -r demo/requirements.txt && ./demo/run-demo.sh
```

| Consumer | Identity | Models | Tools |
| --- | --- | --- | --- |
| MAF agent on Container Apps | user-assigned managed identity | gateway `/openai` (both models) | orders MCP server on APIM |
| Foundry agent (Agent Service) | project managed identity | gateway as BYOM connection | orders MCP server on APIM |

Walkthrough and talk track: [docs/demo.md](docs/demo.md).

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
infra/                Bicep: main + modules (apim, network, foundry, contentsafety, monitoring, ai api, mcp); demo.bicep
policies/fragments/   the 7 pipeline steps, one fragment each
policies/apis/        API policies composing the fragments (models, MCP server, orders sample, A2A profile)
scripts/              setup-entra, deploy, deploy-demo, add-app, destroy
demo/                 MAF agent (Container Apps), Foundry agent script, run-demo.sh
tests/conformance/    runtime, config and observability tests
tests/demo/           MCP, second model and agent checks
tests/load/           k6 load test
docs/                 architecture, design rules, deploy guide, roadmap
```

## Status

v1.1 covers **models and MCP**, with a demo kit for both agent styles. The A2A profile is included as a policy to apply manually ([roadmap](docs/roadmap.md)).
