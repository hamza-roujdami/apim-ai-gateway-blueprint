# Deploy and test

## Prerequisites

- Azure CLI 2.60+ with Bicep (`az bicep upgrade`), Python 3.10+
- On the subscription: **Owner** or **Contributor + User Access Administrator** (the deployment creates role assignments)
- In Entra: permission to create app registrations (Application Developer or higher)
- Quota for the model you choose in the target region

## 1. Pick a model available in your region

```bash
az cognitiveservices model list -l uaenorth \
  --query "[?model.format=='OpenAI'].{name:model.name, version:model.version, skus:join(',', model.skus[].name)}" -o table
```

Choose a name, version and SKU (`Standard` = regional processing, `DataZoneStandard`, `GlobalStandard`). For data residency use `Standard`.

## 2. Configure

| Variable | Default | Meaning |
| --- | --- | --- |
| `RESOURCE_GROUP` | (required) | Target resource group |
| `LOCATION` | (required) | e.g. `uaenorth` |
| `MODEL_NAME`, `MODEL_VERSION` | (required) | From step 1 |
| `MODEL_SKU` | `GlobalStandard` | `Standard` for in-region processing |
| `MODEL_CAPACITY` | `10` | Thousands of TPM |
| `MODEL_DEPLOYMENT_NAME` | `chat-default` | Stable name apps call |
| `MODEL2_NAME`, `MODEL2_VERSION` | (empty) | Optional second model on the same account (needed for the demo's two-model scene) |
| `MODEL2_DEPLOYMENT_NAME` | `chat-fast` | Its stable name |
| `MODEL2_SKU`, `MODEL2_CAPACITY` | `GlobalStandard`, `10` | |
| `ORDERS_MCP` | `true` | Publish the sample orders MCP server (mock REST API exposed as MCP tools) |
| `APIM_SKU` | `StandardV2` | `BasicV2` (dev, no VNet), `StandardV2`, `PremiumV2` |
| `PRIVATE_BACKENDS` | `true` | VNet integration + private Foundry |
| `PRIVATE_INGRESS` | `false` | Private endpoint on APIM, then public access disabled |
| `TPM_PER_CALLER` | `5000` | Token limit per caller per minute |
| `MONTHLY_TOKEN_QUOTA` | `2000000` | Token quota per caller per month |
| `CONTENT_SAFETY` | `false` | Deploy Content Safety + backend |
| `APPLY_CONTENT_SAFETY_POLICY` | `false` | Add step 4 to the API policy |
| `PUBLISHER_EMAIL` | placeholder | APIM publisher email |
| `PREFIX` | `aigw` | Name prefix |

## 3. Deploy

```bash
az login
./scripts/setup-entra.sh        # once: gateway app registration + AIGateway.Invoke role for you
export RESOURCE_GROUP=rg-aigw-test LOCATION=uaenorth MODEL_NAME=<name> MODEL_VERSION=<version> MODEL_SKU=Standard
./scripts/deploy.sh             # ~30-45 min with APIM v2 + private networking
```

## 4. Run the conformance tests

```bash
python -m venv .venv && source .venv/bin/activate
pip install -r tests/requirements.txt
cd tests && pytest -v
```

Optional:

```bash
RUN_LIMIT_TEST=true pytest -v -k token_limit           # deploy with TPM_PER_CALLER=200 first
RUN_METRICS_TEST=true pytest -v -k metrics             # ~5 min after the runtime tests
```

If `PRIVATE_INGRESS=true`, run the runtime tests from a VM or Cloud Shell inside the VNet.

## 5. Enable content safety (optional)

Bicep can't set a managed-identity credential on an APIM backend yet, so this is two steps:

1. Deploy with `CONTENT_SAFETY=true`.
2. Portal: APIM > APIs > Backends > `content-safety` > Authorization credentials > **Managed identity** > System assigned, Resource ID `https://cognitiveservices.azure.com` > Save.
3. Redeploy with `CONTENT_SAFETY=true APPLY_CONTENT_SAFETY_POLICY=true`.

## 6. Onboard an app

```bash
./scripts/add-app.sh <object-id-of-the-app-managed-identity>
```

The app requests a token for `api://<GATEWAY_APP_ID>/.default` and calls `<GATEWAY_URL>/deployments/chat-default/chat/completions?api-version=2024-10-21`.

## Clean up

```bash
./scripts/destroy.sh
```

## 7. Demo agents (optional)

Two agents that use the gateway for both models and tools: see [demo.md](demo.md).

## Known v1 notes

- Custom metric **dimensions** in App Insights may need *Usage and estimated costs > Custom metrics > With dimensions* enabled on the App Insights resource.
- New role assignments can take a few minutes to appear in tokens; if the first call returns 401, get a fresh token.
- The test identity uses Azure CLI pre-authorization on the gateway app. Remove it for production (`setup-entra.sh` prints the app id).
