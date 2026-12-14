// =============================================================================
// APIM AI Gateway Blueprint - v1.1 (models + MCP)
// Consumers -> APIM (Standard v2 / Premium v2) -> private Foundry backends
// See docs/architecture.md for the full picture.
// =============================================================================
targetScope = 'resourceGroup'

@description('Azure region for all resources (e.g. uaenorth).')
param location string = resourceGroup().location

@description('Short prefix used in resource names.')
@maxLength(8)
param prefix string = 'aigw'

@description('APIM v2 tier. BasicV2 has no VNet options: use it only with privateBackends=false.')
@allowed([ 'BasicV2', 'StandardV2', 'PremiumV2' ])
param apimSku string = 'StandardV2'

param publisherEmail string
param publisherName string = 'AI Platform Team'

@description('true = Foundry has public access disabled and APIM reaches it through VNet integration + private endpoint.')
param privateBackends bool = true

@description('true = also create an inbound private endpoint for APIM (public access is disabled by scripts/deploy.sh afterwards).')
param enablePrivateIngress bool = false

@description('Application (client) ID of the gateway Entra app registration (scripts/setup-entra.sh).')
param gatewayAppId string

@description('App role callers must hold to invoke the gateway.')
param gatewayInvokeRole string = 'AIGateway.Invoke'

@description('Model to deploy in Foundry. Check availability: az cognitiveservices model list -l <region> -o table')
param modelName string
param modelVersion string

@description('Stable name apps call. Never expose raw model/version names to apps.')
param modelDeploymentName string = 'chat-default'

@allowed([ 'Standard', 'DataZoneStandard', 'GlobalStandard', 'ProvisionedManaged' ])
param modelSku string = 'GlobalStandard'
param modelCapacity int = 10

@description('Optional second model (e.g. a smaller, cheaper one) published under its own stable name. Empty = skip.')
param model2Name string = ''
param model2Version string = ''
param model2DeploymentName string = 'chat-fast'
param model2Sku string = 'GlobalStandard'
param model2Capacity int = 10

@description('Publish a sample MCP server (orders REST API exposed as MCP tools) governed by the gateway.')
param deployOrdersMcp bool = true

@description('Extra OpenAI-compatible Foundry/Azure OpenAI backends for the pool, e.g. a PAYG account in a 2nd region: [{ name, url, priority, weight }]. The APIM identity needs Cognitive Services OpenAI User on each.')
param additionalBackends array = []

@description('Tokens per minute per caller (Entra object id).')
param tpmPerCaller int = 5000

@description('Monthly token quota per caller.')
param monthlyTokenQuota int = 2000000

@description('Deploy an Azure AI Content Safety account and APIM backend.')
param enableContentSafety bool = false

@description('Include the content-safety fragment in the API policy. Set true only after the backend managed-identity credential is configured (see docs/deploy.md).')
param applyContentSafetyPolicy bool = false

param tags object = {
  workload: 'apim-ai-gateway'
  blueprint: 'v1.1'
}

var suffix = uniqueString(resourceGroup().id)
var names = {
  apim: '${prefix}-apim-${suffix}'
  foundry: '${prefix}-ai-${suffix}'
  contentSafety: '${prefix}-cs-${suffix}'
  vnet: '${prefix}-vnet'
  law: '${prefix}-law-${suffix}'
  appi: '${prefix}-appi-${suffix}'
}
var useVnet = privateBackends && apimSku != 'BasicV2'
var extraDeployments = empty(model2Name) ? [] : [
  {
    name: model2DeploymentName
    model: model2Name
    version: model2Version
    sku: model2Sku
    capacity: model2Capacity
  }
]
var publishedModels = concat([ modelDeploymentName ], map(extraDeployments, d => d.name))

module monitoring 'modules/monitoring.bicep' = {
  name: 'monitoring'
  params: {
    location: location
    lawName: names.law
    appInsightsName: names.appi
    tags: tags
  }
}

module network 'modules/network.bicep' = if (useVnet) {
  name: 'network'
  params: {
    location: location
    vnetName: names.vnet
    apimSku: apimSku
    tags: tags
  }
}

module apim 'modules/apim.bicep' = {
  name: 'apim'
  params: {
    location: location
    name: names.apim
    sku: apimSku
    publisherEmail: publisherEmail
    publisherName: publisherName
    integrationSubnetId: useVnet ? network!.outputs.apimSubnetId : ''
    appInsightsId: monitoring.outputs.appInsightsId
    appInsightsInstrumentationKey: monitoring.outputs.appInsightsInstrumentationKey
    logAnalyticsId: monitoring.outputs.logAnalyticsId
    tags: tags
  }
}

module foundry 'modules/foundry.bicep' = {
  name: 'foundry'
  params: {
    location: location
    name: names.foundry
    publicAccess: !useVnet
    modelName: modelName
    modelVersion: modelVersion
    deploymentName: modelDeploymentName
    deploymentSku: modelSku
    deploymentCapacity: modelCapacity
    extraDeployments: extraDeployments
    apimPrincipalId: apim.outputs.principalId
    peSubnetId: useVnet ? network!.outputs.peSubnetId : ''
    dnsZoneIds: useVnet ? [
      network!.outputs.zoneIds.openai
      network!.outputs.zoneIds.cognitiveservices
      network!.outputs.zoneIds.servicesai
    ] : []
    tags: tags
  }
}

module contentSafety 'modules/contentsafety.bicep' = if (enableContentSafety) {
  name: 'contentSafety'
  params: {
    location: location
    name: names.contentSafety
    publicAccess: !useVnet
    apimPrincipalId: apim.outputs.principalId
    peSubnetId: useVnet ? network!.outputs.peSubnetId : ''
    dnsZoneIds: useVnet ? [ network!.outputs.zoneIds.cognitiveservices ] : []
    tags: tags
  }
}

module apimIngress 'modules/private-endpoint.bicep' = if (useVnet && enablePrivateIngress) {
  name: 'apimIngress'
  params: {
    location: location
    name: '${names.apim}-pe'
    subnetId: network!.outputs.peSubnetId
    targetResourceId: apim.outputs.id
    groupId: 'Gateway'
    dnsZoneIds: [ network!.outputs.zoneIds.apim ]
    tags: tags
  }
}

var primaryBackend = [
  {
    name: 'foundry-primary'
    url: '${foundry.outputs.openAiEndpoint}openai'
    priority: 1
    weight: 100
  }
]

module aiApi 'modules/apim-ai-api.bicep' = {
  name: 'aiApi'
  params: {
    apimName: apim.outputs.name
    backends: concat(primaryBackend, additionalBackends)
    tenantId: tenant().tenantId
    gatewayAppId: gatewayAppId
    gatewayInvokeRole: gatewayInvokeRole
    allowedDeployments: join(publishedModels, ',')
    tpmPerCaller: tpmPerCaller
    monthlyTokenQuota: monthlyTokenQuota
    contentSafetyEndpoint: enableContentSafety ? contentSafety!.outputs.endpoint : ''
    applyContentSafetyPolicy: enableContentSafety && applyContentSafetyPolicy
  }
}

module ordersMcp 'modules/apim-mcp.bicep' = if (deployOrdersMcp) {
  name: 'ordersMcp'
  params: {
    apimName: apim.outputs.name
    authFragmentReady: aiApi.outputs.apiPath
  }
}

output apimName string = apim.outputs.name
output apimId string = apim.outputs.id
output gatewayUrl string = '${apim.outputs.gatewayUrl}/openai'
output foundryName string = foundry.outputs.name
output foundryEndpoint string = foundry.outputs.openAiEndpoint
output modelDeploymentName string = modelDeploymentName
output modelDeployments string = join(publishedModels, ',')
output mcpUrl string = deployOrdersMcp ? '${apim.outputs.gatewayUrl}/${ordersMcp!.outputs.mcpPath}/mcp' : ''
output gatewayBaseUrl string = apim.outputs.gatewayUrl
output logAnalyticsName string = names.law
output appInsightsName string = monitoring.outputs.appInsightsName
output appInsightsAppId string = monitoring.outputs.appInsightsAppId
output privateBackends bool = useVnet
output privateIngress bool = useVnet && enablePrivateIngress
