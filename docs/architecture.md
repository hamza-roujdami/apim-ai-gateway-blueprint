# Architecture

APIM sits between every consumer and every model, MCP tool and agent. Callers sign in with Entra ID, every request passes the same policy steps in order, and APIM reaches private backends with its managed identity.

```mermaid
flowchart LR
  subgraph Consumers
    A[AI apps]
    G[Agents]
    C[Copilot Studio / M365]
    D[Dev tools]
  end
  subgraph Ingress
    FD[Front Door + WAF<br/>public / partner only]
    PE[Private endpoint<br/>hub VNet, ER / VPN]
  end
  subgraph APIM["Azure API Management (Standard v2 / Premium v2)"]
    direction TB
    S1[1 Authenticate] --> S2[2 Authorize] --> S3[3 Limit] --> S4[4 Protect] --> S5[5 Cache] --> S6[6 Route] --> S7[7 Observe]
  end
  subgraph Backends["Backends (private)"]
    F1[Foundry PTU]
    F2[Foundry PAYG / 2nd region]
    SV[Sovereign / partner models]
    EX[External providers via egress firewall]
    MCP[MCP servers]
    A2A[A2A agents]
  end
  Consumers --> FD & PE --> APIM --> Backends
  APIM -. uses .-> P[Entra ID - Key Vault - App Insights / Log Analytics - Azure Policy - Private DNS - IaC]
```

Reference whiteboard: *Enterprise AI Gateway on APIM* (internal).

## What v1 deploys

| Component | Resource | Notes |
| --- | --- | --- |
| Gateway | APIM Standard v2 (default) or Premium v2 / Basic v2 | System-assigned identity, VNet integration when `PRIVATE_BACKENDS=true` |
| Models | Foundry (AIServices) account + 1 deployment named `chat-default` | `disableLocalAuth=true`, public access off when private |
| Network | VNet with delegated APIM subnet (+NSG), private endpoint subnet, private DNS zones | Replace with the customer's hub/spoke in real engagements |
| Ingress (optional) | Inbound private endpoint on APIM, then public access disabled | `PRIVATE_INGRESS=true` |
| Protect (optional) | Azure AI Content Safety + backend | `CONTENT_SAFETY=true` (one portal step, see deploy.md) |
| Observability | Log Analytics, App Insights, APIM logger, diagnostics (metrics on, 0-byte payload logging) | Token metrics namespace `ai-gateway` |
| Identity | Entra app registration with `AIGateway.Invoke` role | `scripts/setup-entra.sh` |

## Pipeline steps -> fragments

| Step | Fragment | What it does |
| --- | --- | --- |
| 1 Authenticate | `ai-01-authenticate` | `validate-azure-ad-token` (audience + `AIGateway.Invoke` role), sets `callerId` (oid) and `callerApp` |
| 2 Authorize | `ai-02-authorize` | Only published stable model names (`allowed-deployments`) |
| 3 Limit | `ai-03-limit` | `llm-token-limit` per caller: TPM (429) + monthly quota (403) |
| 4 Protect | `ai-04-protect` | `llm-content-safety` with prompt shields (optional) |
| 5 Cache | `05-cache.xml` | Semantic cache - not deployed in v1 |
| 6 Route | `ai-06-route` | Strip keys, managed identity to Foundry, priority pool with circuit breakers |
| 7 Observe | `ai-07-observe` | `llm-emit-token-metric` with Caller, App, Model dimensions |

The backend section retries 429/5xx twice; the pool moves to the next healthy backend when a circuit trips.
