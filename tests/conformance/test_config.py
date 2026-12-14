"""Control-plane conformance: the deployed configuration matches the design rules.
Uses your az login session; needs Reader on the resource group."""
import os

import pytest

from conftest import az_json, env

APIM_API = "2024-05-01"


@pytest.fixture(scope="module")
def rg():
    return env("RESOURCE_GROUP")


@pytest.fixture(scope="module")
def apim(rg):
    return az_json("apim", "show", "-g", rg, "-n", env("APIM_NAME"))


@pytest.fixture(scope="module")
def foundry(rg):
    return az_json("cognitiveservices", "account", "show", "-g", rg, "-n", env("FOUNDRY_NAME"))


def test_apim_is_v2_tier(apim):
    assert apim["sku"]["name"] in ("BasicV2", "StandardV2", "PremiumV2")


def test_apim_has_managed_identity(apim):
    assert "SystemAssigned" in apim["identity"]["type"]


def test_foundry_keys_disabled(foundry):
    """Rule: apps never hold model keys."""
    assert foundry["properties"].get("disableLocalAuth") is True


def test_foundry_public_access_disabled_when_private(foundry):
    if os.getenv("PRIVATE_BACKENDS") != "true":
        pytest.skip("PRIVATE_BACKENDS=false")
    assert foundry["properties"].get("publicNetworkAccess") == "Disabled"


def test_apim_vnet_integrated_when_private(apim):
    if os.getenv("PRIVATE_BACKENDS") != "true":
        pytest.skip("PRIVATE_BACKENDS=false")
    assert apim.get("virtualNetworkType") in ("External", "Internal")


def test_apim_public_access_disabled_when_private_ingress(apim):
    if os.getenv("PRIVATE_INGRESS") != "true":
        pytest.skip("PRIVATE_INGRESS=false")
    assert apim.get("publicNetworkAccess") == "Disabled"


def test_models_api_requires_no_subscription_key(rg):
    """Rule: Entra ID, not keys."""
    api = az_json("apim", "api", "show", "-g", rg, "--service-name", env("APIM_NAME"), "--api-id", "azure-openai")
    assert api["subscriptionRequired"] is False


def _policy_xml(rg) -> str:
    sub = az_json("account", "show")["id"]
    url = (f"https://management.azure.com/subscriptions/{sub}/resourceGroups/{rg}/providers/"
           f"Microsoft.ApiManagement/service/{env('APIM_NAME')}/apis/azure-openai/policies/policy"
           f"?format=rawxml&api-version={APIM_API}")
    return az_json("rest", "--method", "get", "--url", url)["properties"]["value"]


@pytest.mark.parametrize("fragment", ["ai-01-authenticate", "ai-02-authorize", "ai-03-limit", "ai-06-route", "ai-07-observe"])
def test_models_api_runs_pipeline_step(rg, fragment):
    assert fragment in _policy_xml(rg)


def test_appinsights_custom_metrics_enabled(rg):
    """Required by llm-emit-token-metric."""
    sub = az_json("account", "show")["id"]
    url = (f"https://management.azure.com/subscriptions/{sub}/resourceGroups/{rg}/providers/"
           f"Microsoft.ApiManagement/service/{env('APIM_NAME')}/diagnostics/applicationinsights?api-version={APIM_API}")
    diag = az_json("rest", "--method", "get", "--url", url)
    assert diag["properties"].get("metrics") is True


def test_no_payload_logging_at_global_scope(rg):
    """Rule: no prompt logging by default; also protects MCP streaming."""
    sub = az_json("account", "show")["id"]
    url = (f"https://management.azure.com/subscriptions/{sub}/resourceGroups/{rg}/providers/"
           f"Microsoft.ApiManagement/service/{env('APIM_NAME')}/diagnostics/applicationinsights?api-version={APIM_API}")
    props = az_json("rest", "--method", "get", "--url", url)["properties"]
    for side in ("frontend", "backend"):
        for direction in ("request", "response"):
            body = (((props.get(side) or {}).get(direction) or {}).get("body") or {})
            assert body.get("bytes", 0) == 0, f"{side}.{direction} logs {body.get('bytes')} bytes"


def test_mcp_servers_require_gateway_auth(apim):
    """Rule: every MCP server on the gateway authenticates callers like the models API."""
    base = f"https://management.azure.com{apim['id']}"
    apis = az_json("rest", "--method", "GET", "--uri",
                   f"{base}/apis?api-version=2025-09-01-preview&$filter=type eq 'mcp'")
    servers = [a["name"] for a in apis.get("value", [])]
    if not servers:
        pytest.skip("no MCP servers published")
    for name in servers:
        policy = az_json("rest", "--method", "GET", "--uri",
                         f"{base}/apis/{name}/policies/policy?api-version=2025-09-01-preview&format=rawxml")
        value = policy["properties"]["value"]
        assert "ai-01-authenticate" in value or "validate-azure-ad-token" in value, name
        assert "context.Response.Body" not in value, f"{name}: never buffer MCP responses"
