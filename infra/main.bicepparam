// Values come from environment variables so one file works for every customer.
// scripts/deploy.sh sets / validates them. See docs/deploy.md for the full list.
using './main.bicep'

param location = readEnvironmentVariable('LOCATION', 'uaenorth')
param prefix = readEnvironmentVariable('PREFIX', 'aigw')
param apimSku = readEnvironmentVariable('APIM_SKU', 'StandardV2')
param publisherEmail = readEnvironmentVariable('PUBLISHER_EMAIL', 'platform-team@contoso.com')
param privateBackends = bool(readEnvironmentVariable('PRIVATE_BACKENDS', 'true'))
param enablePrivateIngress = bool(readEnvironmentVariable('PRIVATE_INGRESS', 'false'))
param gatewayAppId = readEnvironmentVariable('GATEWAY_APP_ID', '')
param modelName = readEnvironmentVariable('MODEL_NAME', '')
param modelVersion = readEnvironmentVariable('MODEL_VERSION', '')
param modelDeploymentName = readEnvironmentVariable('MODEL_DEPLOYMENT_NAME', 'chat-default')
param modelSku = readEnvironmentVariable('MODEL_SKU', 'GlobalStandard')
param modelCapacity = int(readEnvironmentVariable('MODEL_CAPACITY', '10'))
param tpmPerCaller = int(readEnvironmentVariable('TPM_PER_CALLER', '5000'))
param monthlyTokenQuota = int(readEnvironmentVariable('MONTHLY_TOKEN_QUOTA', '2000000'))
param enableContentSafety = bool(readEnvironmentVariable('CONTENT_SAFETY', 'false'))
param applyContentSafetyPolicy = bool(readEnvironmentVariable('APPLY_CONTENT_SAFETY_POLICY', 'false'))
