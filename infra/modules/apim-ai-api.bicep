// The AI surface of the gateway: named values, the 7-step policy fragments,
// backend pool with circuit breakers, and the Azure OpenAI-compatible API.
param apimName string

@description('[{ name, url, priority, weight }] - url ends with /openai')
param backends array
param tenantId string
param gatewayAppId string
param gatewayInvokeRole string
@description('Comma-separated list of stable model names (deployment names) apps may call.')
param allowedDeployments string
param tpmPerCaller int
param monthlyTokenQuota int
param contentSafetyEndpoint string = ''
param applyContentSafetyPolicy bool = false

var openAiSpecUrl = 'https://raw.githubusercontent.com/Azure/azure-rest-api-specs/main/specification/cognitiveservices/data-plane/AzureOpenAI/inference/stable/2024-10-21/inference.json'

resource apim 'Microsoft.ApiManagement/service@2024-05-01' existing = {
  name: apimName
}

// ---------- Named values (policy configuration, no secrets) ----------
var namedValues = [
  { name: 'tenant-id', value: tenantId }
  { name: 'gateway-app-id', value: gatewayAppId }
  { name: 'gateway-audience-uri', value: 'api://${gatewayAppId}' }
  { name: 'gateway-invoke-role', value: gatewayInvokeRole }
  { name: 'allowed-deployments', value: allowedDeployments }
  { name: 'tpm-per-caller', value: string(tpmPerCaller) }
  { name: 'monthly-token-quota', value: string(monthlyTokenQuota) }
]

resource nv 'Microsoft.ApiManagement/service/namedValues@2024-05-01' = [for v in namedValues: {
  parent: apim
  name: v.name
  properties: {
    displayName: v.name
    value: v.value
    secret: false
  }
}]

// ---------- Backends: one per model endpoint + a priority pool ----------
resource modelBackends 'Microsoft.ApiManagement/service/backends@2024-05-01' = [for b in backends: {
  parent: apim
  name: b.name
  properties: {
    description: 'Model backend ${b.name}'
    url: b.url
    protocol: 'http'
    circuitBreaker: {
      rules: [
        {
          name: 'trip-on-throttle-or-failure'
          failureCondition: {
            count: 3
            interval: 'PT1M'
            statusCodeRanges: [
              { min: 429, max: 429 }
              { min: 500, max: 503 }
            ]
          }
          tripDuration: 'PT1M'
          acceptRetryAfter: true
        }
      ]
    }
  }
}]

resource pool 'Microsoft.ApiManagement/service/backends@2024-05-01' = {
  parent: apim
  name: 'foundry-pool'
  properties: {
    description: 'Priority pool: lower priority number is preferred (PTU first, PAYG spillover).'
    type: 'Pool'
    pool: {
      services: [for (b, i) in backends: {
        id: modelBackends[i].id
        priority: b.priority
        weight: b.weight
      }]
    }
  }
}

resource csBackend 'Microsoft.ApiManagement/service/backends@2024-05-01' = if (!empty(contentSafetyEndpoint)) {
  parent: apim
  name: 'content-safety'
  properties: {
    description: 'Azure AI Content Safety. Set Authorization credentials = Managed identity (https://cognitiveservices.azure.com) - see docs/deploy.md'
    url: contentSafetyEndpoint
    protocol: 'http'
  }
}

// ---------- Policy fragments: the 7-step pipeline ----------
var coreFragments = [
  { name: 'ai-01-authenticate', value: loadTextContent('../../policies/fragments/01-authenticate.xml') }
  { name: 'ai-02-authorize', value: loadTextContent('../../policies/fragments/02-authorize.xml') }
  { name: 'ai-03-limit', value: loadTextContent('../../policies/fragments/03-limit.xml') }
  { name: 'ai-06-route', value: loadTextContent('../../policies/fragments/06-route.xml') }
  { name: 'ai-07-observe', value: loadTextContent('../../policies/fragments/07-observe.xml') }
]

resource fragments 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = [for f in coreFragments: {
  parent: apim
  name: f.name
  properties: {
    format: 'rawxml'
    value: f.value
  }
  dependsOn: [
    nv
    pool
  ]
}]

resource protectFragment 'Microsoft.ApiManagement/service/policyFragments@2024-05-01' = if (applyContentSafetyPolicy) {
  parent: apim
  name: 'ai-04-protect'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/fragments/04-protect.xml')
  }
  dependsOn: [
    csBackend
  ]
}

// ---------- API ----------
resource api 'Microsoft.ApiManagement/service/apis@2024-05-01' = {
  parent: apim
  name: 'azure-openai'
  properties: {
    displayName: 'AI models (Azure OpenAI compatible)'
    path: 'openai'
    protocols: [ 'https' ]
    subscriptionRequired: false // callers use Entra ID, never keys
    format: 'openapi+json-link'
    value: openAiSpecUrl
  }
}

var apiPolicyTemplate = loadTextContent('../../policies/apis/models-api.xml')
var protectInclude = applyContentSafetyPolicy ? '<include-fragment fragment-id="ai-04-protect" />' : ''

resource apiPolicy 'Microsoft.ApiManagement/service/apis/policies@2024-05-01' = {
  parent: api
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: replace(apiPolicyTemplate, '<!-- STEP-4-PROTECT -->', protectInclude)
  }
  dependsOn: [
    fragments
    protectFragment
  ]
}

output apiPath string = api.properties.path
