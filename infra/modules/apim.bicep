// APIM v2 instance: system-assigned identity, optional VNet integration (outbound),
// App Insights logger with custom metrics (required by llm-emit-token-metric), diagnostics to Log Analytics.
param location string
param name string
param sku string
param publisherEmail string
param publisherName string
@description('Delegated subnet for outbound VNet integration. Empty = no VNet.')
param integrationSubnetId string = ''
param appInsightsId string
@secure()
param appInsightsInstrumentationKey string
param logAnalyticsId string
param tags object

resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: name
  location: location
  tags: tags
  sku: {
    name: sku
    capacity: 1
  }
  identity: { type: 'SystemAssigned' }
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
    // Public access can only be disabled after an inbound private endpoint exists (scripts/deploy.sh does it).
    publicNetworkAccess: 'Enabled'
    virtualNetworkType: empty(integrationSubnetId) ? 'None' : 'External'
    virtualNetworkConfiguration: empty(integrationSubnetId) ? null : {
      subnetResourceId: integrationSubnetId
    }
  }
}

resource logger 'Microsoft.ApiManagement/service/loggers@2024-05-01' = {
  parent: apim
  name: 'appinsights'
  properties: {
    loggerType: 'applicationInsights'
    resourceId: appInsightsId
    credentials: {
      instrumentationKey: appInsightsInstrumentationKey
    }
  }
}

resource appInsightsDiag 'Microsoft.ApiManagement/service/diagnostics@2024-05-01' = {
  parent: apim
  name: 'applicationinsights'
  properties: {
    loggerId: logger.id
    alwaysLog: 'allErrors'
    metrics: true
    verbosity: 'information'
    httpCorrelationProtocol: 'W3C'
    sampling: {
      samplingType: 'fixed'
      percentage: 100
    }
    // Never log bodies at global scope: it breaks MCP streaming and risks PII.
    frontend: {
      request: { body: { bytes: 0 } }
      response: { body: { bytes: 0 } }
    }
    backend: {
      request: { body: { bytes: 0 } }
      response: { body: { bytes: 0 } }
    }
  }
}

resource diagSettings 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = {
  scope: apim
  name: 'to-log-analytics'
  properties: {
    workspaceId: logAnalyticsId
    logAnalyticsDestinationType: 'Dedicated'
    logs: [
      {
        categoryGroup: 'allLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

output id string = apim.id
output name string = apim.name
output gatewayUrl string = apim.properties.gatewayUrl
output principalId string = apim.identity.principalId
