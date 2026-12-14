// Sample MCP backend governed by the gateway.
// A small "orders" REST API (mocked inside APIM, no extra compute) is exposed as an MCP server:
// its operations become MCP tools. Swap the mock for your real API (set serviceUrl, drop the
// return-response) and keep the same MCP server + policy.
// MCP management needs API version 2025-09-01-preview or later.
param apimName string

@description('Any output of the AI API module: makes this module wait until the ai-01-authenticate fragment exists.')
param authFragmentReady string

param mcpServerId string = 'orders-mcp'

resource apim 'Microsoft.ApiManagement/service@2025-09-01-preview' existing = {
  name: apimName
}

// ---------- Backing REST API (mock) ----------
resource ordersApi 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: 'orders-api'
  properties: {
    displayName: 'Orders (sample backing API for MCP)'
    description: 'Mock orders API used as the backing API of the orders MCP server. ${authFragmentReady}'
    path: 'orders'
    protocols: [ 'https' ]
    subscriptionRequired: false
    serviceUrl: 'https://orders.invalid' // never called: the policy returns mock data
  }
}

var getOrderDescription = 'Get the status, items and expected delivery date of one order by its order id (for example ORD-1001).'
var listOrdersDescription = 'List the most recent orders with their id, status and total.'

resource getOrder 'Microsoft.ApiManagement/service/apis/operations@2025-09-01-preview' = {
  parent: ordersApi
  name: 'get-order'
  properties: {
    displayName: 'getOrderStatus'
    description: getOrderDescription
    method: 'GET'
    urlTemplate: '/orders/{orderId}'
    templateParameters: [
      {
        name: 'orderId'
        type: 'string'
        required: true
        description: 'Order id, for example ORD-1001'
      }
    ]
  }
}

resource listOrders 'Microsoft.ApiManagement/service/apis/operations@2025-09-01-preview' = {
  parent: ordersApi
  name: 'list-orders'
  properties: {
    displayName: 'listRecentOrders'
    description: listOrdersDescription
    method: 'GET'
    urlTemplate: '/orders'
  }
}

resource ordersPolicy 'Microsoft.ApiManagement/service/apis/policies@2025-09-01-preview' = {
  parent: ordersApi
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/orders-api.xml')
  }
}

// ---------- MCP server: operations become tools ----------
resource mcpServer 'Microsoft.ApiManagement/service/apis@2025-09-01-preview' = {
  parent: apim
  name: mcpServerId
  properties: {
    type: 'mcp'
    displayName: 'Orders MCP server'
    description: 'Order lookup tools for agents, governed by the AI gateway.'
    path: mcpServerId
    protocols: [ 'https' ]
    subscriptionRequired: false // callers use Entra ID, never keys
  }
}

var tools = [
  { name: 'getOrderStatus', op: 'get-order', description: getOrderDescription }
  { name: 'listRecentOrders', op: 'list-orders', description: listOrdersDescription }
]

resource mcpTools 'Microsoft.ApiManagement/service/apis/tools@2025-09-01-preview' = [for t in tools: {
  parent: mcpServer
  name: t.name
  properties: {
    displayName: t.name
    description: t.description
    operationId: resourceId('Microsoft.ApiManagement/service/apis/operations', apimName, ordersApi.name, t.op)
  }
  dependsOn: [
    getOrder
    listOrders
  ]
}]

resource mcpPolicy 'Microsoft.ApiManagement/service/apis/policies@2025-09-01-preview' = {
  parent: mcpServer
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: loadTextContent('../../policies/apis/mcp-server.xml')
  }
  dependsOn: [
    mcpTools
  ]
}

output mcpPath string = mcpServer.properties.path
