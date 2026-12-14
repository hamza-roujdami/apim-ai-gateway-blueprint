"""Observability conformance: token metrics reach Application Insights.
Ingestion takes a few minutes, so this is opt-in: RUN_METRICS_TEST=true after running test_runtime.
Requires: az extension add -n application-insights"""
import os

import pytest

from conftest import az_json, env


@pytest.mark.skipif(os.getenv("RUN_METRICS_TEST") != "true", reason="set RUN_METRICS_TEST=true ~5 min after test_runtime")
def test_token_metrics_arrive_with_caller_dimension():
    query = (
        "customMetrics | where timestamp > ago(2h) "
        "| where name in ('Total Tokens', 'Prompt Tokens', 'Completion Tokens') "
        "| summarize n = count() by tostring(customDimensions['Caller'])"
    )
    result = az_json("monitor", "app-insights", "query", "--app", env("APPINSIGHTS_APP_ID"),
                     "--analytics-query", query)
    rows = result["tables"][0]["rows"]
    assert rows, "no token metrics found - check App Insights logger, diagnostics metrics=true"
    assert any(r[0] not in ("", "unknown") for r in rows), rows
