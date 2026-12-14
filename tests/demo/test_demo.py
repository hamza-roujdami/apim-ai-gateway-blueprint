"""Demo kit checks: second model, MCP server governed by the gateway, and the two agents.
Runs after scripts/deploy-demo.sh. Skips cleanly when the demo is not deployed."""
import json
import os

import pytest
import requests
from dotenv import load_dotenv

from conftest import ROOT, API_VERSION, env

load_dotenv(ROOT / ".env.demo")

MCP_HEADERS = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}


def mcp_rpc(url, method, token=None, session=None, params=None, rid=1):
    headers = dict(MCP_HEADERS)
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if session:
        headers["Mcp-Session-Id"] = session
    body = {"jsonrpc": "2.0", "id": rid, "method": method, "params": params or {}}
    return requests.post(url, headers=headers, json=body, timeout=60)


def rpc_result(resp):
    """Streamable HTTP answers with JSON or with SSE 'data:' lines."""
    if resp.headers.get("Content-Type", "").startswith("text/event-stream"):
        for line in resp.text.splitlines():
            if line.startswith("data:"):
                return json.loads(line[5:])
        raise AssertionError("no data in SSE response")
    return resp.json()


@pytest.fixture(scope="module")
def mcp_url():
    return env("MCP_URL")


def test_mcp_without_token_is_rejected(mcp_url):
    assert mcp_rpc(mcp_url, "initialize").status_code == 401


def test_mcp_lists_order_tools(mcp_url, gateway_token):
    init = mcp_rpc(mcp_url, "initialize", gateway_token, params={
        "protocolVersion": "2025-06-18", "capabilities": {},
        "clientInfo": {"name": "conformance", "version": "1"}})
    assert init.status_code == 200, init.text
    session = init.headers.get("Mcp-Session-Id")
    tools = mcp_rpc(mcp_url, "tools/list", gateway_token, session, rid=2)
    assert tools.status_code == 200, tools.text
    names = {t["name"] for t in rpc_result(tools)["result"]["tools"]}
    assert {"getOrderStatus", "listRecentOrders"} <= names


def test_every_published_model_answers(chat, gateway_token):
    models = [m for m in env("MODEL_DEPLOYMENTS").split(",") if m]
    for m in models:
        r = chat(m, gateway_token)
        assert r.status_code == 200, f"{m}: {r.status_code} {r.text[:200]}"


def test_maf_agent_uses_model_and_tool_through_gateway():
    url = env("AGENT_URL")
    r = requests.post(f"{url}/ask", json={"question": "Where is order ORD-1001?"}, timeout=120)
    assert r.status_code == 200, r.text
    body = r.json()
    assert "getOrderStatus" in body["tools"], body
    assert "ship" in body["answer"].lower(), body


@pytest.mark.skipif(os.getenv("RUN_FOUNDRY_AGENT_TEST", "false") != "true",
                    reason="set RUN_FOUNDRY_AGENT_TEST=true (creates an agent version in the consumer project)")
def test_foundry_agent_through_gateway():
    import subprocess, sys
    out = subprocess.run([sys.executable, str(ROOT / "demo" / "foundry_agent.py"), "Where is order ORD-1002?"],
                         capture_output=True, text=True, timeout=300)
    assert out.returncode == 0, out.stderr[-2000:]
    assert "process" in out.stdout.lower(), out.stdout
