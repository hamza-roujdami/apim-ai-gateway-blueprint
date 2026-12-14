"""MAF agent on Azure Container Apps - consumer #1 of the AI gateway.

Everything goes through APIM:
  * model calls  -> {GATEWAY_BASE_URL}/openai/deployments/{model}/chat/completions
  * tool calls   -> {MCP_URL}  (orders MCP server published on APIM)
Both use one Entra token for the gateway app, from the container app's managed identity.
No model keys, no Foundry endpoint, no tool URLs other than the gateway.
"""
import os

from agent_framework import Agent, MCPStreamableHTTPTool
from agent_framework.openai import OpenAIChatCompletionClient
from azure.identity import DefaultAzureCredential, get_bearer_token_provider
from fastapi import FastAPI
from openai import AsyncAzureOpenAI
from pydantic import BaseModel

GATEWAY_BASE_URL = os.environ["GATEWAY_BASE_URL"].rstrip("/")
GATEWAY_SCOPE = os.environ["GATEWAY_SCOPE"]
MODEL = os.environ.get("MODEL_DEPLOYMENT_NAME", "chat-default")
MCP_URL = os.environ.get("MCP_URL", "")
API_VERSION = os.environ.get("OPENAI_API_VERSION", "2024-10-21")

INSTRUCTIONS = (
    "You are an order support assistant. Use the order tools to look up orders. "
    "Answer in two sentences or fewer. If a tool is unavailable, say so."
)

# AZURE_CLIENT_ID (set by Bicep) makes DefaultAzureCredential use the user-assigned identity.
credential = DefaultAzureCredential()
token_provider = get_bearer_token_provider(credential, GATEWAY_SCOPE)

gateway = AsyncAzureOpenAI(
    azure_endpoint=GATEWAY_BASE_URL,  # the gateway, not Foundry
    api_version=API_VERSION,
    azure_ad_token_provider=token_provider,
)

app = FastAPI(title="MAF agent behind the AI gateway")


class Ask(BaseModel):
    question: str
    model: str | None = None  # optional: another model name published on the gateway


@app.get("/healthz")
def healthz():
    return {"status": "ok", "model": MODEL, "mcp": bool(MCP_URL)}


@app.post("/ask")
async def ask(body: Ask):
    client = OpenAIChatCompletionClient(model=body.model or MODEL, async_client=gateway)
    if not MCP_URL:
        agent = Agent(client, INSTRUCTIONS, name="orders-agent")
        result = await agent.run(body.question)
        return {"answer": result.text, "model": body.model or MODEL, "tools": []}

    mcp = MCPStreamableHTTPTool(
        name="orders",
        url=MCP_URL,
        header_provider=lambda _: {"Authorization": f"Bearer {token_provider()}"},
        approval_mode="never_require",
        load_prompts=False,  # APIM MCP servers expose tools only
    )
    async with mcp:
        agent = Agent(client, INSTRUCTIONS, name="orders-agent", tools=[mcp])
        result = await agent.run(body.question)
    used = sorted({
        c.name for m in result.messages for c in (m.contents or [])
        if getattr(c, "type", "") == "function_call" and getattr(c, "name", None)
    })
    return {"answer": result.text, "model": body.model or MODEL, "tools": used}
