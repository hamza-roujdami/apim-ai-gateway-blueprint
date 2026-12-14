"""Foundry agent (Agent Service) - consumer #2 of the AI gateway.

The agent lives in a separate "consumer" Foundry project that has NO model deployments.
Two identities reach the gateway, on purpose:
  * model calls -> project connection "ai-gateway" (BYOM, type API Management), authenticated
                   with the PROJECT managed identity: model connections support an API key or the
                   project managed identity, not a per-agent identity. Attribution = per project.
  * tool calls  -> project connection "orders-mcp" (remote tool), authenticated with the AGENT
                   identity (agentic-identity). Attribution = per agent.
Every new agent gets its own Entra agent identity with no permissions. This script grants it the
gateway invoke role right after creating the agent (scripts/add-app.sh), then runs it.

Usage:  python demo/foundry_agent.py "Where is order ORD-1002?"
Reads .env / .env.demo / .env.entra. Uses your az login (Foundry User on the project, and rights
to create app role assignments on the gateway app for the first run).
"""
import os
import subprocess
import sys
import time
from pathlib import Path

from azure.ai.projects import AIProjectClient
from azure.ai.projects.models import MCPTool, PromptAgentDefinition
from azure.identity import AzureCliCredential
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
for f in (".env", ".env.entra", ".env.demo"):
    load_dotenv(ROOT / f)

endpoint = os.environ["PROJECT_ENDPOINT"]
model_connection = os.environ.get("MODEL_CONNECTION_NAME", "ai-gateway")
model = os.environ.get("FOUNDRY_AGENT_MODEL") or os.environ["MODEL_DEPLOYMENT_NAME"]
mcp_url = os.environ["MCP_URL"]
mcp_connection = os.environ.get("MCP_CONNECTION_NAME", "orders-mcp")
question = sys.argv[1] if len(sys.argv) > 1 else "Where is order ORD-1002 and when will it arrive?"

project = AIProjectClient(endpoint=endpoint, credential=AzureCliCredential())
mcp_connection_id = project.connections.get(mcp_connection).id

agent = project.agents.create_version(
    agent_name="orders-agent-via-gateway",
    definition=PromptAgentDefinition(
        model=f"{model_connection}/{model}",  # BYOM: the model is served through APIM
        instructions=(
            "You are an order support assistant. Use the order tools to look up orders. "
            "Answer in two sentences or fewer."
        ),
        tools=[
            MCPTool(
                server_label="orders",
                server_url=mcp_url,
                project_connection_id=mcp_connection_id,  # agent identity -> gateway token
                require_approval="never",
            )
        ],
    ),
)
print(f"agent: {agent.name} v{agent.version}  model: {model_connection}/{model}")

# The agent identity persists across versions: grant it the gateway role once.
identity = getattr(agent, "instance_identity", None)
agent_oid = getattr(identity, "principal_id", None) if identity else None
if agent_oid:
    print(f"agent identity (tool calls):     {agent_oid}")
    print(f"project identity (model calls):  {os.environ.get('PROJECT_PRINCIPAL_ID', '?')}")
    marker = ROOT / f".agent-granted-{agent_oid}"
    if not marker.exists():
        subprocess.run([str(ROOT / "scripts" / "add-app.sh"), agent_oid], check=True)
        marker.touch()
        wait = int(os.environ.get("AGENT_GRANT_WAIT", "120"))
        print(f"New role grant: waiting {wait}s for it to reach tokens (set AGENT_GRANT_WAIT to change).")
        time.sleep(wait)
else:
    print("!! No agent identity on this agent version: tool calls will fail with agentic-identity auth.")

openai = project.get_openai_client()
response = openai.responses.create(
    input=question,
    extra_body={"agent_reference": {"name": agent.name, "type": "agent_reference"}},
)
print(f"Q: {question}\nA: {response.output_text}")
