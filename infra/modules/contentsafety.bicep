// Azure AI Content Safety for the llm-content-safety policy (step 4 Protect).
param location string
param name string
param publicAccess bool
param apimPrincipalId string
param peSubnetId string = ''
param dnsZoneIds array = []
param tags object

// Cognitive Services User (required by llm-content-safety)
var csUserRoleId = 'a97b65f3-24c7-4388-baec-2e87135dc908'

resource account 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: name
  location: location
  tags: tags
  kind: 'ContentSafety'
  sku: { name: 'S0' }
  properties: {
    customSubDomainName: name
    disableLocalAuth: true
    publicNetworkAccess: publicAccess ? 'Enabled' : 'Disabled'
    networkAcls: {
      defaultAction: publicAccess ? 'Allow' : 'Deny'
    }
  }
}

resource apimCanCall 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: account
  name: guid(account.id, apimPrincipalId, csUserRoleId)
  properties: {
    principalId: apimPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', csUserRoleId)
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

output endpoint string = 'https://${name}.cognitiveservices.azure.com'
