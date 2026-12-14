// Foundry (AIServices) account with keys disabled, model deployments behind stable names,
// and the APIM managed identity as the only intended caller.
param location string
param name string
param publicAccess bool
param modelName string
param modelVersion string
param deploymentName string
param deploymentSku string
param deploymentCapacity int
@description('More model deployments on the same account, each behind its own stable name: [{ name, model, version, sku, capacity }].')
param extraDeployments array = []
param apimPrincipalId string
param peSubnetId string = ''
param dnsZoneIds array = []
param tags object

// Cognitive Services OpenAI User
var openAiUserRoleId = '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd'

resource account 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: name
  location: location
  tags: tags
  kind: 'AIServices'
  sku: { name: 'S0' }
  identity: { type: 'SystemAssigned' }
  properties: {
    customSubDomainName: name
    disableLocalAuth: true
    publicNetworkAccess: publicAccess ? 'Enabled' : 'Disabled'
    networkAcls: {
      defaultAction: publicAccess ? 'Allow' : 'Deny'
    }
  }
}

resource deployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: account
  name: deploymentName
  sku: {
    name: deploymentSku
    capacity: deploymentCapacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: modelName
      version: modelVersion
    }
  }
}

@batchSize(1) // deployments on one account must be created one at a time
resource extra 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = [for d in extraDeployments: {
  parent: account
  name: d.name
  sku: {
    name: d.sku
    capacity: d.capacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: d.model
      version: d.version
    }
  }
  dependsOn: [
    deployment
  ]
}]

resource apimCanCall 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: account
  name: guid(account.id, apimPrincipalId, openAiUserRoleId)
  properties: {
    principalId: apimPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', openAiUserRoleId)
  }
}

module pe 'private-endpoint.bicep' = if (!empty(peSubnetId)) {
  name: '${name}-pe'
  params: {
    location: location
    name: '${name}-pe'
    subnetId: peSubnetId
    targetResourceId: account.id
    groupId: 'account'
    dnsZoneIds: dnsZoneIds
    tags: tags
  }
}

output name string = account.name
output id string = account.id
output openAiEndpoint string = 'https://${name}.openai.azure.com/'
