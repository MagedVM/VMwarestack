# Bootstrap Guide — One-Time Setup

## Before running any Terraform or Ansible code:

### 1. Create the Azure bootstrap resources
```bash
# Resource group for automation infra
az group create --name rg-automation --location westeurope     # CHANGE: your region

# Storage account for Terraform state
az storage account create \
  --name stterraformstate$(date +%s | tail -c 5) \             # Unique name required
  --resource-group rg-automation \
  --sku Standard_LRS

# Blob container for state files
az storage container create \
  --name tfstate \
  --account-name <storage-account-name>

# Key Vault for all secrets
az keyvault create \
  --name kv-automation-prod \                                  # CHANGE: unique name
  --resource-group rg-automation

# Service Principal for Terraform + pipelines
az ad sp create-for-rbac --name sp-automation --role Contributor \
  --scopes /subscriptions/<subscription-id>
# SAVE THE OUTPUT — you need clientId, clientSecret, tenantId
```

### 2. Store secrets in Key Vault
```bash
az keyvault secret set --vault-name kv-automation-prod --name vcenter-password --value "<pass>"
az keyvault secret set --vault-name kv-automation-prod --name arm-client-id --value "<id>"
az keyvault secret set --vault-name kv-automation-prod --name arm-client-secret --value "<secret>"
az keyvault secret set --vault-name kv-automation-prod --name arm-tenant-id --value "<tenant>"
az keyvault secret set --vault-name kv-automation-prod --name arm-subscription-id --value "<sub>"
```

### 3. Create the VM template in vCenter
- Install Ubuntu 22.04 (or your preferred OS)
- Install open-vm-tools, python3, python3-pip
- Create the ansible user with SSH key
- Convert to template

### 4. Set up Azure DevOps
- Create project → import this Git repo
- Create Variable Group linked to Key Vault
- Create self-hosted agent pool + register agent
- Create environments: dev, staging, prod (add approval on prod)
- Create pipeline from azure-pipelines.yml
