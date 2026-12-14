// =============================================================================
// Demo consumers for the APIM AI Gateway Blueprint (v1.1)
// Two agents that reach models and tools ONLY through the gateway:
//   1. A Microsoft Agent Framework (MAF) agent on Azure Container Apps (user-assigned identity)
//   2. A Foundry agent (Agent Service) in a separate "consumer" Foundry project, using the
//      gateway as a bring-your-own-model connection (project managed identity)
// Deploy with scripts/deploy-demo.sh after scripts/deploy.sh.
// =============================================================================
targetScope = 'resourceGroup'

param location string = resourceGroup().location
@maxLength(8)
param prefix string = 'aigw'

@description('APIM gateway base URL, e.g. https://x.azure-api.net')
param apimGatewayUrl string
param gatewayAppId string
@description('Comma-separated stable model names published on the gateway.')
param modelDeployments string
param mcpUrl string

@description('Log Analytics workspace from the core deployment (Container Apps logs go there).')
param logAnalyticsName string

@description('Container image for the MAF agent. The default placeholder is replaced by scripts/deploy-demo.sh.')
param agentImage string = 'mcr.microsoft.com/k8se/quickstart:latest'
param agentPort int = 80

@description('Public IP allowed to call the MAF agent endpoint (your IP, set by deploy-demo.sh). Empty = open.')
param callerIp string = ''

@description('Object id of the person running the demo: gets Foundry User on the agents project.')
param deployerPrincipalId string

param tags object = {
  workload: 'apim-ai-gateway'
  blueprint: 'v1.1-demo'
}

var suffix = uniqueString(resourceGroup().id)
var names = {
  identity: '${prefix}-agent-id'
  acr: '${prefix}acr${suffix}'
  env: '${prefix}-cae'
  app: 'maf-agent'
  agentsAccount: '${prefix}-agents-${suffix}'
  project: 'agents'
}
var modelList = split(modelDeployments, ',')
var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'
var acrPullRoleId = '7f951dda-4ed3-4680-a7ca-43fe172d538d'

// ---------------- Consumer 1: MAF agent on Container Apps ----------------
resource agentIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: names.identity
  location: location
  tags: tags
}

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: names.acr
  location: location
  tags: tags
  sku: { name: 'Basic' }
  properties: {
    adminUserEnabled: false
  }
}

resource acrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: acr
  name: guid(acr.id, agentIdentity.id, acrPullRoleId)
  properties: {
    principalId: agentIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', acrPullRoleId)
  }
}

resource law 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: logAnalyticsName
}

resource env 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: names.env
  location: location
  tags: tags
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: law.properties.customerId
        sharedKey: law.listKeys().primarySharedKey
      }
    }
  }
}

var usesAcr = startsWith(agentImage, acr.properties.loginServer)

resource app 'Microsoft.App/containerApps@2024-03-01' = {
  name: names.app
  location: location
  tags: tags
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${agentIdentity.id}': {}
    }
  }
  properties: {
    managedEnvironmentId: env.id
    configuration: {
      ingress: {
        external: true
        targetPort: agentPort
        transport: 'auto'
        ipSecurityRestrictions: empty(callerIp) ? [] : [
          {
            name: 'demo-caller'
            action: 'Allow'
            ipAddressRange: '${callerIp}/32'
          }
        ]
      }
      registries: usesAcr ? [
        {
          server: acr.properties.loginServer
          identity: agentIdentity.id
        }
      ] : []
    }
    template: {
      containers: [
        {
          name: 'agent'
          image: agentImage
          resources: {
            cpu: json('0.5')
            memory: '1Gi'
          }
          env: [
            { name: 'AZURE_CLIENT_ID', value: agentIdentity.properties.clientId }
            { name: 'GATEWAY_BASE_URL', value: apimGatewayUrl }
            { name: 'GATEWAY_SCOPE', value: 'api://${gatewayAppId}/.default' }
            { name: 'MODEL_DEPLOYMENT_NAME', value: modelList[0] }
            { name: 'MCP_URL', value: mcpUrl }
            { name: 'OPENAI_API_VERSION', value: '2024-10-21' }
          ]
        }
      ]
      scale: {
        minReplicas: 0
        maxReplicas: 2
      }
    }
  }
  dependsOn: [
    acrPull
  ]
}

// ---------------- Consumer 2: Foundry agent (separate consumer project) ----------------
// Public access stays on so you can create and run the agent from your laptop; keys are off.
// The project reaches models and tools only through the gateway.
resource agentsAccount 'Microsoft.CognitiveServices/accounts@2025-06-01' = {
  name: names.agentsAccount
  location: location
  tags: tags
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: names.agentsAccount
    allowProjectManagement: true
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
  }
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-06-01' = {
  parent: agentsAccount
  name: names.project
  location: location
  tags: tags
  identity: { type: 'SystemAssigned' }
  properties: {
    displayName: 'Agents behind the AI gateway'
    description: 'Consumer project: models and tools come only from the APIM AI gateway.'
  }
}

resource deployerIsFoundryUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: project
  name: guid(project.id, deployerPrincipalId, foundryUserRoleId)
  properties: {
    principalId: deployerPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
  }
}

// Bring-your-own-model connection: the gateway's models API, called with the project's managed
// identity for the gateway app (audience api://<gatewayAppId>). The identity also needs the gateway
// invoke role (scripts/deploy-demo.sh runs add-app.sh for it).
resource gatewayModels 'Microsoft.CognitiveServices/accounts/projects/connections@2025-06-01' = {
  parent: project
  name: 'ai-gateway'
  properties: {
    category: 'ApiManagement'
    target: '${apimGatewayUrl}/openai'
    authType: 'AAD'
    isSharedToAll: false
    metadata: {
      deploymentInPath: 'true'
      inferenceAPIVersion: '2024-10-21'
      audience: 'api://${gatewayAppId}'
      models: string(map(modelList, m => {
        name: m
        properties: {
          model: {
            name: m
            version: ''
            format: 'OpenAI'
          }
        }
      }))
    }
  }
}

output agentIdentityPrincipalId string = agentIdentity.properties.principalId
output agentIdentityClientId string = agentIdentity.properties.clientId
output acrName string = acr.name
output acrLoginServer string = acr.properties.loginServer
output agentUrl string = 'https://${app.properties.configuration.ingress.fqdn}'
output projectEndpoint string = 'https://${names.agentsAccount}.services.ai.azure.com/api/projects/${names.project}'
output projectId string = project.id
output projectPrincipalId string = project.identity.principalId
output modelConnectionName string = gatewayModels.name
