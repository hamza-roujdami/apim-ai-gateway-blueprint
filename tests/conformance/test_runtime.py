"""Runtime conformance: calls through the gateway prove the design rules hold.
Run from a network that can reach the gateway (inside the VNet if PRIVATE_INGRESS=true)."""
import os

import pytest
import requests

from conftest import API_VERSION, env


def test_rule_no_token_is_rejected(chat, deployment):
    """Rule: Entra ID for every caller."""
    r = chat(deployment, token=None)
    assert r.status_code == 401, r.text


def test_rule_token_for_another_audience_is_rejected(chat, deployment, credential):
    """Rule: only tokens issued for the gateway are accepted."""
    wrong = credential.get_token("https://management.azure.com/.default").token
    r = chat(deployment, token=wrong)
    assert r.status_code == 401, r.text


def test_valid_call_succeeds_and_reports_tokens(chat, deployment, gateway_token):
    """Happy path: authenticated caller, published model, managed identity to backend."""
    r = chat(deployment, gateway_token)
    assert r.status_code == 200, r.text
    assert r.json()["choices"], r.text
    assert "x-ai-remaining-tokens" in {h.lower() for h in r.headers}, dict(r.headers)


def test_rule_unpublished_model_is_blocked(chat, gateway_token):
    """Rule: only stable model names published on the gateway can be called."""
    r = chat("not-a-published-model", gateway_token)
    assert r.status_code in (403, 404), r.text


def test_streaming_works_through_gateway(chat, deployment, gateway_token):
    r = chat(deployment, gateway_token, stream=True)
    assert r.status_code == 200, r.text
    assert "text/event-stream" in r.headers.get("Content-Type", "")
    first = next(r.iter_lines(), b"")
    assert first.startswith(b"data:"), first


def test_rule_backend_rejects_direct_calls(credential):
    """Rule: apps never call the model directly. Foundry has keys disabled and,
    with private backends, public network access disabled."""
    endpoint = env("FOUNDRY_ENDPOINT").rstrip("/")
    dep = env("MODEL_DEPLOYMENT_NAME")
    url = f"{endpoint}/openai/deployments/{dep}/chat/completions?api-version={API_VERSION}"
    body = {"messages": [{"role": "user", "content": "hi"}]}

    # 1) a key is never accepted
    try:
        r = requests.post(url, headers={"api-key": "not-a-real-key"}, json=body, timeout=30)
        assert r.status_code in (401, 403), f"key call returned {r.status_code}: {r.text}"
    except requests.exceptions.ConnectionError:
        pass  # not reachable at all from here: also a pass

    # 2) with private backends, even a valid Entra token from outside is refused
    if os.getenv("PRIVATE_BACKENDS", "false") == "true":
        token = credential.get_token("https://cognitiveservices.azure.com/.default").token
        try:
            r = requests.post(url, headers={"Authorization": f"Bearer {token}"}, json=body, timeout=30)
            assert r.status_code == 403, f"direct Entra call returned {r.status_code}: {r.text}"
        except requests.exceptions.ConnectionError:
            pass


@pytest.mark.skipif(os.getenv("RUN_LIMIT_TEST") != "true", reason="set RUN_LIMIT_TEST=true (use a low TPM_PER_CALLER)")
def test_rule_token_limit_returns_429(chat, deployment, gateway_token):
    """Rule: per-caller token limits. Deploy with e.g. TPM_PER_CALLER=200 to make this fast."""
    prompt = "Write three sentences about clouds."
    for _ in range(int(os.getenv("LIMIT_TEST_MAX_CALLS", "40"))):
        r = chat(deployment, gateway_token, prompt=prompt)
        if r.status_code == 429:
            assert "Retry-After" in r.headers
            return
        assert r.status_code == 200, r.text
    pytest.fail("token limit never returned 429 - check tpm-per-caller")
