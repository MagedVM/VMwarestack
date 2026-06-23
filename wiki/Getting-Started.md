# Getting Started

This guide walks through the initial setup required before using this repository.

## Prerequisites

### Required Access

| System | Access Level | Purpose |
|--------|--------------|---------|
| Azure Subscription | Contributor | Create resources, Key Vault access |
| VMware vCenter | VM Admin (scoped) | Create/modify VMs in target folders |
| Azure DevOps | Project Admin | Create pipelines, variable groups |
| SSH | Key pair | Ansible connectivity to VMs |

### Required Tools

Install on your workstation or build agent:

```bash
# Python and pip
python3 --version  # 3.8+

# Terraform
terraform version  # 1.5+

# Ansible
pip install ansible-core pyVmomi azure-mgmt-resource
ansible --version  # 2.14+

# Azure CLI
az version

# jq (for parsing JSON in scripts)
jq --version
```

## Bootstrap Setup (One-Time)

### Step 1: Create Azure Foundation

```bash
# Set your subscription
az account set --subscription "<your-subscription-id>"

# Create resource group for automation infrastructure
az group create \
  --name rg-automation \
  --location westeurope  # CHANGE: your region

# Create storage account for Terraform state
# Name must be globally unique, 3-24 lowercase letters/numbers
STORAGE_NAME="stterraformstate$(date +%s | tail -c 6)"
az storage account create \
  --name $STORAGE_NAME \
  --resource-group rg-automation \
  --sku Standard_LRS \
  --encryption-services blob

# Create container for state files
az storage container create \
  --name tfstate \
  --account-name $STORAGE_NAME

# Create Key Vault for secrets
az keyvault create \
  --name kv-automation-prod \
  --resource-group rg-automation \
  --enable-rbac-authorization false

echo "Storage account: $STORAGE_NAME"
```

### Step 2: Create Service Principal

```bash
# Create SP with Contributor role
SP_OUTPUT=$(az ad sp create-for-rbac \
  --name sp-terraform-automation \
  --role Contributor \
  --scopes /subscriptions/<subscription-id>)

# Extract values
echo $SP_OUTPUT | jq .

# SAVE THESE VALUES - you need them for Key Vault
# appId = ARM_CLIENT_ID
# password = ARM_CLIENT_SECRET
# tenant = ARM_TENANT_ID
```

### Step 3: Store Secrets in Key Vault

```bash
VAULT_NAME="kv-automation-prod"

# Azure credentials
az keyvault secret set --vault-name $VAULT_NAME \
  --name arm-client-id --value "<appId from SP>"

az keyvault secret set --vault-name $VAULT_NAME \
  --name arm-client-secret --value "<password from SP>"

az keyvault secret set --vault-name $VAULT_NAME \
  --name arm-tenant-id --value "<tenant from SP>"

az keyvault secret set --vault-name $VAULT_NAME \
  --name arm-subscription-id --value "<subscription-id>"

# VMware credentials
az keyvault secret set --vault-name $VAULT_NAME \
  --name vcenter-host --value "vcenter.corp.local"

az keyvault secret set --vault-name $VAULT_NAME \
  --name vcenter-user --value "svc-terraform@vsphere.local"

az keyvault secret set --vault-name $VAULT_NAME \
  --name vcenter-password --value "<vcenter-password>"

# Terraform state storage account name
az keyvault secret set --vault-name $VAULT_NAME \
  --name tf-state-storage-account --value "$STORAGE_NAME"
```

### Step 4: Create VMware Template

On vCenter, create a VM template with:

1. **Operating System**: Ubuntu 22.04 LTS (or RHEL 8/9)
2. **Required Packages**:
   ```bash
   sudo apt update
   sudo apt install -y open-vm-tools python3 python3-pip
   ```
3. **Ansible User**:
   ```bash
   sudo useradd -m -s /bin/bash ansible
   sudo mkdir -p /home/ansible/.ssh
   # Add your Ansible SSH public key
   echo "ssh-rsa AAAA..." | sudo tee /home/ansible/.ssh/authorized_keys
   sudo chmod 700 /home/ansible/.ssh
   sudo chmod 600 /home/ansible/.ssh/authorized_keys
   sudo chown -R ansible:ansible /home/ansible/.ssh
   # Allow passwordless sudo
   echo "ansible ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/ansible
   ```
4. **Convert to Template**: Right-click VM → Template → Convert to Template

### Step 5: Set Up Azure DevOps

1. **Create Project**
   - Azure DevOps → New Project → Import this Git repository

2. **Create Variable Group**
   - Pipelines → Library → Variable Groups → New
   - Name: `kv-secrets`
   - Link to Azure Key Vault → Select your vault
   - Authorize secrets: all secrets created above

3. **Create Self-Hosted Agent**
   - Project Settings → Agent Pools → Add Pool → Self-hosted
   - Name: `self-hosted-infra`
   - Download and configure agent on a Linux VM that can reach:
     - vCenter on port 443
     - Azure APIs over HTTPS

4. **Create Environments**
   - Pipelines → Environments → New
   - Create: `dev`, `staging`, `prod`
   - For `prod`: Add Approvals and Checks → Approvals → Add approvers

5. **Create Pipeline**
   - Pipelines → New Pipeline → Azure Repos Git
   - Select repository → Existing Azure Pipelines YAML file
   - Path: `infrastructure/azure-pipelines.yml`

## First Deployment

### Local Testing (Recommended First)

```bash
cd infrastructure/terraform

# Set environment variables
export ARM_CLIENT_ID="<from-keyvault>"
export ARM_CLIENT_SECRET="<from-keyvault>"
export ARM_TENANT_ID="<from-keyvault>"
export ARM_SUBSCRIPTION_ID="<from-keyvault>"

# Initialize Terraform
terraform init \
  -backend-config="resource_group_name=rg-automation" \
  -backend-config="storage_account_name=<storage-account>" \
  -backend-config="container_name=tfstate" \
  -backend-config="key=dev/terraform.tfstate"

# Plan for dev environment
terraform plan -var-file=environments/dev.tfvars

# Review the plan output carefully
# Apply when ready
terraform apply -var-file=environments/dev.tfvars
```

### Ansible Configuration

```bash
cd infrastructure/ansible

# Install required collections
ansible-galaxy collection install -r requirements.yml

# Test connectivity (after VMs are created)
ansible all -i inventory/ -m ping

# Run full configuration
ansible-playbook site.yml -i inventory/
```

## Next Steps

- [Terraform Guide](Terraform-Guide.md) - Deep dive into infrastructure modules
- [Ansible Guide](Ansible-Guide.md) - Understanding roles and playbooks
- [Pipeline Reference](Pipeline-Reference.md) - CI/CD workflow details
