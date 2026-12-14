"""Shared fixtures. Reads .env (written by scripts/deploy.sh) and .env.entra (scripts/setup-entra.sh).
Authentication uses your `az login` session (AzureCliCredential)."""
import json
import os
import subprocess
from pathlib import Path

import pytest
import requests
from azure.identity import AzureCliCredential
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
load_dotenv(ROOT / ".env")
load_dotenv(ROOT / ".env.entra")

API_VERSION = os.getenv("OPENAI_API_VERSION", "2024-10-21")


def env(name: str) -> str:
    value = os.getenv(name)
    if not value:
        pytest.skip(f"{name} not set - run scripts/deploy.sh first")
    return value


def flag(name: str) -> bool:
    return os.getenv(name, "false").lower() == "true"


@pytest.fixture(scope="session")
def credential():
    return AzureCliCredential()


@pytest.fixture(scope="session")
def gateway_url() -> str:
    return env("GATEWAY_URL").rstrip("/")


@pytest.fixture(scope="session")
def deployment() -> str:
    return env("MODEL_DEPLOYMENT_NAME")


@pytest.fixture(scope="session")
def gateway_token(credential) -> str:
    app_id = env("GATEWAY_APP_ID")
    return credential.get_token(f"api://{app_id}/.default").token


@pytest.fixture(scope="session")
def chat(gateway_url):
    """Return a function that calls chat completions through the gateway."""

    def _chat(deployment: str, token: str | None, stream: bool = False, prompt: str = "Reply with the single word OK."):
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        body = {"messages": [{"role": "user", "content": prompt}], "stream": stream}
        return requests.post(
            f"{gateway_url}/deployments/{deployment}/chat/completions?api-version={API_VERSION}",
            headers=headers, json=body, timeout=120, stream=stream,
        )

    return _chat


def az_json(*args: str):
    """Run an az CLI command and return parsed JSON."""
    out = subprocess.run(["az", *args, "-o", "json"], check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else None
