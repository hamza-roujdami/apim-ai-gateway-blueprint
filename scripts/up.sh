#!/usr/bin/env bash
# One command: Entra setup -> gateway -> demo agents -> tests.
# Picks two chat models available in your region unless MODEL_NAME / MODEL2_NAME are set.
# Usage:
#   az login && az account set -s "<subscription name or id>"
#   RESOURCE_GROUP=rg-aigw-demo LOCATION=uaenorth PUBLISHER_EMAIL=you@contoso.com ./scripts/up.sh
set -euo pipefail
cd "$(dirname "$0")/.."

export RESOURCE_GROUP="${RESOURCE_GROUP:-rg-aigw-demo}"
export LOCATION="${LOCATION:-uaenorth}"
export PUBLISHER_EMAIL="${PUBLISHER_EMAIL:-$(az account show --query user.name -o tsv)}"
export MODEL_SKU="${MODEL_SKU:-Standard}"   # in-region processing by default
export MODEL2_SKU="${MODEL2_SKU:-$MODEL_SKU}"
export PRIVATE_INGRESS=false                # the demo agents call the gateway over the internet

step() { printf '\n\033[1;34m### %s\033[0m\n' "$1"; }

step "0/5 Checks"
for c in az python3 curl; do command -v "$c" >/dev/null || { echo "missing: $c" >&2; exit 1; }; done
command -v azd >/dev/null || echo "!! azd not found: the Foundry agent's MCP connection will need the portal (docs/demo.md)"
az account show --query "{subscription:name, user:user.name, tenant:tenantId}" -o table
for p in Microsoft.ApiManagement Microsoft.CognitiveServices Microsoft.App Microsoft.ContainerRegistry \
         Microsoft.OperationalInsights Microsoft.Insights Microsoft.Network Microsoft.ManagedIdentity; do
  az provider register -n "$p" -o none
done

if [[ -z "${MODEL_NAME:-}" ]]; then
  step "Picking models available in $LOCATION with SKU $MODEL_SKU"
  az cognitiveservices model list -l "$LOCATION" -o json > .models.json
  read -r MODEL_NAME MODEL_VERSION MODEL2_NAME MODEL2_VERSION < <(python3 - "$MODEL_SKU" <<'PY'
import json, sys
sku = sys.argv[1]
models = json.load(open(".models.json"))
avail = {}
for m in models:
    mm = m.get("model", {})
    if mm.get("format") != "OpenAI":
        continue
    if not any(s.get("name") == sku for s in mm.get("skus", [])):
        continue
    if "chatCompletion" not in (mm.get("capabilities") or {}):
        continue
    if (mm.get("lifecycleStatus") or "").lower() == "deprecated":
        continue
    avail.setdefault(mm["name"], []).append(mm["version"])
big = ["gpt-5.1", "gpt-5", "gpt-4.1", "gpt-4o"]
small = ["gpt-5-mini", "gpt-4.1-mini", "gpt-4o-mini", "gpt-5-nano", "gpt-4.1-nano"]
pick = lambda prefs: next(((n, sorted(avail[n])[-1]) for n in prefs if n in avail), None)
a, b = pick(big) or pick(small), pick(small) or pick(big)
if not a:
    sys.exit("no chat model with SKU %s in this region: set MODEL_NAME/MODEL_VERSION/MODEL_SKU" % sku)
print(a[0], a[1], b[0], b[1])
PY
)
  export MODEL_NAME MODEL_VERSION MODEL2_NAME MODEL2_VERSION
  rm -f .models.json
fi
echo "Models: chat-default = $MODEL_NAME ($MODEL_VERSION), chat-fast = ${MODEL2_NAME:-none} (${MODEL2_VERSION:-})"

step "1/5 Entra app registration for the gateway"
if [[ -f .env.entra ]]; then echo "reusing .env.entra"; else ./scripts/setup-entra.sh; fi

step "2/5 Gateway (APIM v2 takes ~15-40 minutes the first time)"
./scripts/deploy.sh

step "3/5 Demo agents"
./scripts/deploy-demo.sh

step "4/5 Test dependencies"
python3 -m venv .venv
.venv/bin/pip install -q -r tests/requirements.txt -r demo/requirements.txt

step "5/5 Conformance + demo tests (role grants can take a few minutes: rerun if auth tests fail)"
(cd tests && ../.venv/bin/pytest -v) || echo "!! Some tests failed - wait 5 minutes and rerun: (cd tests && ../.venv/bin/pytest -v)"

echo
echo "Ready. Demo:  source .venv/bin/activate && ./demo/run-demo.sh"
