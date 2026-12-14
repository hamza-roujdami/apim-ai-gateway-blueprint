// Spoke VNet for the gateway: APIM integration subnet + private endpoint subnet + private DNS zones.
// In a customer landing zone, replace this module with references to the existing hub/spoke.
param location string
param vnetName string
param apimSku string
param tags object
param addressPrefix string = '10.20.0.0/16'
param apimSubnetPrefix string = '10.20.1.0/24'
param peSubnetPrefix string = '10.20.2.0/24'

// Standard v2 integration -> Microsoft.Web/serverFarms; Premium v2 -> Microsoft.ApiManagement/service
// https://learn.microsoft.com/azure/api-management/integrate-vnet-outbound
var apimDelegation = apimSku == 'PremiumV2' ? 'Microsoft.ApiManagement/service' : 'Microsoft.Web/serverFarms'

resource apimNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: '${vnetName}-apim-nsg'
  location: location
  tags: tags
  properties: {
    securityRules: [
      {
        name: 'Allow-KeyVault-Outbound'
        properties: {
          priority: 100
          direction: 'Outbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourceAddressPrefix: 'VirtualNetwork'
          sourcePortRange: '*'
          destinationAddressPrefix: 'AzureKeyVault'
          destinationPortRange: '443'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ addressPrefix ] }
    subnets: [
      {
        name: 'snet-apim'
        properties: {
          addressPrefix: apimSubnetPrefix
          networkSecurityGroup: { id: apimNsg.id }
          delegations: [
            {
              name: 'apim-delegation'
              properties: { serviceName: apimDelegation }
            }
          ]
        }
      }
      {
        name: 'snet-private-endpoints'
        properties: {
          addressPrefix: peSubnetPrefix
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
    ]
  }
}

var zoneNames = {
  openai: 'privatelink.openai.azure.com'
  cognitiveservices: 'privatelink.cognitiveservices.azure.com'
  servicesai: 'privatelink.services.ai.azure.com'
  apim: 'privatelink.azure-api.net'
}

resource zones 'Microsoft.Network/privateDnsZones@2024-06-01' = [for z in items(zoneNames): {
  name: z.value
  location: 'global'
  tags: tags
}]

resource links 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = [for (z, i) in items(zoneNames): {
  parent: zones[i]
  name: '${vnetName}-link'
  location: 'global'
  properties: {
    registrationEnabled: false
    virtualNetwork: { id: vnet.id }
  }
}]

output vnetId string = vnet.id
output apimSubnetId string = vnet.properties.subnets[0].id
output peSubnetId string = vnet.properties.subnets[1].id
output zoneIds object = {
  apim: zones[0].id
  cognitiveservices: zones[1].id
  openai: zones[2].id
  servicesai: zones[3].id
}
