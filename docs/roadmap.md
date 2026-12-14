# Roadmap

| Version | Scope |
| --- | --- |
| v1 | Models: APIM v2 + private Foundry, 7-step pipeline (steps 1, 2, 3, 6, 7; 4 optional), Entra setup, conformance tests, CI |
| **v1.1 (this)** | Second model, MCP server governed by the gateway (orders sample), demo kit: MAF agent on Container Apps + Foundry agent (BYOM via APIM), demo tests |
| v1.1.x | A2A agent API deployed with its policy profile (`a2a-agent.xml`) and tests |
| v1.2 | Semantic cache (Azure Managed Redis + embeddings backend), unified model API for multi-provider (OpenAI + Anthropic backends) |
| v1.3 | Front Door + WAF ingress, second region, workbook dashboard (tokens per app, 429s, latency, backend health), alerts |
| v2 | Terraform parity, APIOps pipeline for policy changes, per-team products/workspaces |
