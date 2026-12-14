"""Foundry agent (Agent Service) - consumer #2 of the AI gateway.

The agent lives in a separate "consumer" Foundry project that has NO model deployments.
  * model  -> the project's ApiManagement connection "ai-gateway" (BYOM), model "<connection>/<name>"
  * tools  -> the orders MCP server on APIM, through the project connection "orders-mcp"
Both calls are made by the project's managed identity with a token for the gateway app.

Usage:  python demo/foundry_agent.py "Where is order ORD-1002?"
Reads .env.demo (scripts/deploy-demo.sh). Uses your az login (Foundry User on the project).
"""
import os
import sys
from pathlib import Path

from azure.ai.projects import AIProjectClient
from azure.ai.projects.models import MCPTool, PromptAgentDefinition
from azure.identity import AzureCliCredential
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
load_dotenv(ROOT / ".env")
load_dotenv(ROOT / ".env.demo")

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
                project_connection_id=mcp_connection_id,  # project managed identity -> gateway token
                require_approval="never",
            )
        ],
    ),
)
print(f"agent: {agent.name} v{agent.version}  model: {model_connection}/{model}")

openai = project.get_openai_client()
response = openai.responses.create(
    input=question,
    extra_body={"agent_reference": {"name": agent.name, "type": "agent_reference"}},
)
print(f"Q: {question}\nA: {response.output_text}")
