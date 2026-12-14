// Load test through the gateway (rule: load test before go-live).
// Usage:
//   export GATEWAY_URL=... MODEL_DEPLOYMENT_NAME=chat-default
//   export TOKEN=$(az account get-access-token --scope api://$GATEWAY_APP_ID/.default --query accessToken -o tsv)
//   k6 run tests/load/k6-chat.js
// Raise TPM_PER_CALLER for the test identity first, or you are load testing the token limit.
import http from 'k6/http';
import { check } from 'k6';

export const options = {
  stages: [
    { duration: '1m', target: 5 },
    { duration: '3m', target: 20 },
    { duration: '1m', target: 0 },
  ],
  thresholds: {
    http_req_failed: ['rate<0.02'],
    http_req_duration: ['p(95)<8000'],
  },
};

const url = `${__ENV.GATEWAY_URL}/deployments/${__ENV.MODEL_DEPLOYMENT_NAME}/chat/completions?api-version=2024-10-21`;

export default function () {
  const res = http.post(url, JSON.stringify({ messages: [{ role: 'user', content: 'Reply with OK.' }] }), {
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${__ENV.TOKEN}` },
  });
  check(res, { 'status 200': (r) => r.status === 200, 'not throttled': (r) => r.status !== 429 });
}
