# Configuration Guide: Environment Setup

Quick reference for all customizations required to deploy this hybrid automation platform across dev, staging, and production environments.

## Overview

Every section marked with `# CHANGE:` in the codebase requires customization for your environment. This document lists all required changes organized by section.

---

## 1. Azure Subscription & Foundation

**File:** `infrastructure/docs/runbooks/bootstrap.md`

| Change | What | Example |
|--------|------|---------|
| Resource Group | Create per environment | `rg-automation`, `rg-dev`, `rg-prod` |
| Storage Account | Terraform state backend | `stterraformstateXXXXX` |
| Key Vault | Secrets storage | `kv-automation-prod` |
| Service Principal | Terraform authentication | `sp-terraform-automation` |

**Bootstrap Command:**
```bash
# Run once per Azure subscription
az group create --name rg-automation --location westeurope
az keyvault create --name kv-automation-prod --resource-group rg-automation
```

---

## 2. Terraform: Global Variables

**File:** `infrastructure/terraform/variables.tf`

### General Variables

```hcl
variable "project_name" {
  default = "hybrid"  # CHANGE: your project name (no spaces)
}

variable "key_vault_name" {
  default = "kv-automation-prod"  # CHANGE: match your Key Vault
}

variable "key_vault_rg" {
  default = "rg-automation"  # CHANGE: resource group with Key Vault
}
```

### VMware/vSphere Variables

```hcl
variable "vsphere_server" {
  default = "vcenter.corp.local"  # CHANGE: your vCenter FQDN or IP
}

variable "vsphere_user" {
  default = "svc-terraform@vsphere.local"  # CHANGE: service account name
}

variable "vsphere_datacenter" {
  default = "DC01"  # CHANGE: your datacenter name in vCenter
}

variable "vsphere_datastore" {
  default = "SAN-Datastore01"  # CHANGE: your datastore name
}

variable "vsphere_network" {
  default = "VM Network"  # CHANGE: port group name in vCenter
}

variable "vsphere_template" {
  default = "ubuntu22-template"  # CHANGE: template name (or rhel8-template)
}

variable "vsphere_folder" {
  default = "/DC01/vm/Terraform-Managed"  # CHANGE: folder path in vCenter
}

variable "vsphere_vm_ip_base" {
  default = "192.168.10.50"  # CHANGE: your on-prem IP range
}

variable "vsphere_vm_gateway" {
  default = "192.168.10.1"  # CHANGE: your gateway
}

variable "vsphere_vm_dns" {
  default = ["192.168.10.10", "8.8.8.8"]  # CHANGE: your DNS servers
}

variable "vsphere_vm_domain" {
  default = "corp.local"  # CHANGE: your domain
}
```

### Azure Variables

```hcl
variable "azure_location" {
  default = "westeurope"  # CHANGE: your Azure region (westeurope, eastus, etc.)
}

variable "azure_vm_size" {
  default = "Standard_B2s"  # CHANGE: per environment (B2s for dev, D4s for prod)
}

variable "azure_vm_admin_user" {
  default = "azureuser"  # CHANGE: preferred admin username
}

variable "azure_vm_ssh_public_key_path" {
  default = "~/.ssh/ansible_id_rsa.pub"  # CHANGE: path to your SSH public key
}

variable "azure_vnet_address_space" {
  default = ["10.0.0.0/16"]  # CHANGE: avoid conflicts with on-prem network
}

variable "azure_subnet_web_prefix" {
  default = ["10.0.1.0/24"]  # CHANGE: web tier subnet
}

variable "azure_subnet_db_prefix" {
  default = ["10.0.2.0/24"]  # CHANGE: database tier subnet
}
```

### Tags (for cost tracking)

```hcl
variable "common_tags" {
  default = {
    ManagedBy   = "Terraform"
    Project     = "hybrid-automation"     # CHANGE: your project
    Owner       = "infra-team"            # CHANGE: your team
    CostCenter  = "IT-001"                # CHANGE: your cost center
  }
}
```

---

## 3. Terraform: Environment Files

**Files:** `infrastructure/terraform/environments/dev.tfvars` and `prod.tfvars`

### dev.tfvars (Development)

```hcl
environment          = "dev"
azure_vm_count       = 1
azure_vm_size        = "Standard_B2s"
vsphere_vm_count     = 1
vsphere_cluster      = "Dev-Cluster"  # CHANGE: your dev cluster name
```

### prod.tfvars (Production)

```hcl
environment          = "prod"
azure_vm_count       = 3
azure_vm_size        = "Standard_D4s_v3"  # CHANGE: larger for prod
vsphere_vm_count     = 3
vsphere_cluster      = "Prod-Cluster"  # CHANGE: your prod cluster name
```

**Pattern for staging:**
```hcl
# staging.tfvars
environment          = "staging"
azure_vm_count       = 2
azure_vm_size        = "Standard_D2s_v3"
vsphere_vm_count     = 2
vsphere_cluster      = "Staging-Cluster"  # CHANGE: your staging cluster
```

---

## 4. Azure Key Vault Secrets

**Location:** Azure Portal → Key Vault → Secrets

Store these secrets (never commit to Git):

```bash
# Azure authentication (for Terraform & Ansible)
az keyvault secret set --vault-name kv-automation-prod \
  --name arm-client-id --value "<service-principal-app-id>"

az keyvault secret set --vault-name kv-automation-prod \
  --name arm-client-secret --value "<service-principal-password>"

az keyvault secret set --vault-name kv-automation-prod \
  --name arm-tenant-id --value "<azure-tenant-id>"

az keyvault secret set --vault-name kv-automation-prod \
  --name arm-subscription-id --value "<subscription-id>"

# VMware credentials
az keyvault secret set --vault-name kv-automation-prod \
  --name vcenter-host --value "vcenter.corp.local"

az keyvault secret set --vault-name kv-automation-prod \
  --name vcenter-user --value "svc-terraform@vsphere.local"

az keyvault secret set --vault-name kv-automation-prod \
  --name vcenter-password --value "<vcenter-password>"

# Terraform state storage
az keyvault secret set --vault-name kv-automation-prod \
  --name tf-state-storage-account --value "stterraformstateXXXXX"

# Azure Arc (for onboarding VMware VMs)
az keyvault secret set --vault-name kv-automation-prod \
  --name arc-sp-id --value "<arc-service-principal-id>"

az keyvault secret set --vault-name kv-automation-prod \
  --name arc-sp-secret --value "<arc-service-principal-secret>"

# Optional: RHEL registration
az keyvault secret set --vault-name kv-automation-prod \
  --name rhel-org-id --value "123456789"

az keyvault secret set --vault-name kv-automation-prod \
  --name rhel-activation-key --value "prod-vms"
```

---

## 5. Azure DevOps Pipeline Configuration

**File:** `infrastructure/azure-pipelines.yml`

### Pipeline Variables

```yaml
variables:
  - group: kv-secrets                    # CHANGE: match your variable group name
  - name: TF_WORKSPACE
    value: prod                          # CHANGE: dev | staging | prod
  - name: TF_WORKING_DIR
    value: terraform
  - name: ANSIBLE_WORKING_DIR
    value: ansible
```

### Agent Pool

```yaml
pool:
  name: self-hosted-infra               # CHANGE: your self-hosted pool name
```

### Environment Approval (Production)

```yaml
- stage: Apply
  jobs:
    - deployment: TerraformApply
      environment: prod                 # CHANGE: match your ADO environment
```

### Storage Backend Configuration

```yaml
- script: |
    terraform init \
      -backend-config="resource_group_name=rg-automation" \
      -backend-config="storage_account_name=$(tf-state-storage-account)" \
      -backend-config="container_name=tfstate" \
      -backend-config="key=$(TF_WORKSPACE)/terraform.tfstate"
```

---

## 6. Ansible Configuration

**File:** `infrastructure/ansible/group_vars/all.yml`

```yaml
# Environment identifier
env: "{{ lookup('env', 'ENV') | default('dev') }}"

# NTP/Time synchronization
common_timezone: "Europe/Amsterdam"      # CHANGE: your timezone
common_ntp_servers:
  - 0.pool.ntp.org                       # CHANGE: if using internal NTP

# Monitoring (Azure Monitor)
monitoring_workspace_id: "XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX"  # CHANGE: your workspace ID
monitoring_workspace_key: "{{ lookup('env', 'MONITOR_WORKSPACE_KEY') }}"
```

---

## 7. Ansible Inventory

### Azure Inventory Plugin

**File:** `infrastructure/ansible/inventory/azure.yml`

```yaml
plugin: azure.azcollection.azure_rm
auth_source: env                        # Uses: AZURE_SUBSCRIPTION_ID, etc.
include_vm_resource_groups:
  - "hybrid-*-rg"                       # CHANGE: match your RG naming pattern
```

### VMware Inventory Plugin

**File:** `infrastructure/ansible/inventory/vmware.yml`

```yaml
plugin: community.vmware.vmware_vm_inventory
hostname: "{{ lookup('env', 'VCENTER_HOST') }}"
username: "{{ lookup('env', 'VCENTER_USER') }}"
password: "{{ lookup('env', 'VCENTER_PASS') }}"
validate_certs: false                   # CHANGE: set true in production
```

---

## 8. Ansible Roles Variables

### common role

**File:** `infrastructure/ansible/roles/common/defaults/main.yml`

```yaml
common_timezone: "Europe/Amsterdam"     # CHANGE: your timezone
common_ntp_servers:                     # CHANGE: your NTP servers
  - 0.pool.ntp.org
```

### monitoring role

**File:** `infrastructure/ansible/roles/monitoring/defaults/main.yml`

```yaml
monitoring_workspace_id: "XXXXXXXX"     # CHANGE: Azure Log Analytics workspace ID
monitoring_workspace_key: "XXXXXXXX"    # CHANGE: workspace key (from Key Vault)
```

### firewall role

**File:** `infrastructure/ansible/roles/firewall/defaults/main.yml`

```yaml
firewall_allowed_tcp_ports:
  - 22                                  # CHANGE: add/remove ports per environment
  - 80
  - 443
firewall_allowed_services:
  - ssh
```

### nginx_vhost role

**File:** `infrastructure/ansible/roles/nginx_vhost/defaults/main.yml`

```yaml
nginx_vhost_server_name: "www.example.com"  # CHANGE: your domain
nginx_vhost_root: "/var/www/html"           # CHANGE: document root
nginx_vhost_index: "index.html"
```

### arc_onboard role

**File:** `infrastructure/ansible/roles/arc_onboard/defaults/main.yml`

```yaml
arc_resource_group: "rg-arc-machines"   # CHANGE: your Arc resource group
arc_location: "westeurope"              # CHANGE: your region
arc_tenant_id: "{{ lookup('env', 'ARC_TENANT_ID') }}"
arc_subscription_id: "{{ lookup('env', 'ARC_SUBSCRIPTION_ID') }}"
arc_sp_id: "{{ lookup('env', 'ARC_SP_ID') }}"
arc_sp_secret: "{{ lookup('env', 'ARC_SP_SECRET') }}"
```

---

## 9. Quick Deployment Checklist

Use this checklist for each environment:

### [ ] Pre-Deployment

- [ ] Azure resource group created
- [ ] Key Vault with all secrets populated
- [ ] Service Principals created with correct roles
- [ ] Self-hosted agent running and healthy
- [ ] SSH keys generated and distributed
- [ ] vCenter template created and tested
- [ ] Azure DevOps pipeline created

### [ ] Terraform Configuration

- [ ] `variables.tf` customized for your infrastructure
- [ ] `environments/dev.tfvars` (or staging/prod) created
- [ ] Backend configuration updated
- [ ] All vSphere variables set correctly
- [ ] Azure region and sizes appropriate for environment

### [ ] Ansible Configuration

- [ ] `inventory/azure.yml` resource group filter correct
- [ ] `inventory/vmware.yml` vCenter connection info set
- [ ] `group_vars/all.yml` environment values set
- [ ] All role defaults customized
- [ ] SSH key accessible to Ansible

### [ ] Azure DevOps

- [ ] Variable group linked to Key Vault
- [ ] Self-hosted agent pool configured
- [ ] Environments (dev/staging/prod) created
- [ ] Approvals configured for prod
- [ ] Pipeline YAML references match your setup

### [ ] Secrets (Never Commit!)

- [ ] All secrets in Key Vault (not in code)
- [ ] `.gitignore` includes `*.tfvars` and sensitive files
- [ ] Audit Key Vault access logs

---

## 10. Environment-Specific Examples

### Development Environment

```hcl
# terraform/environments/dev.tfvars
environment          = "dev"
azure_vm_count       = 1
azure_vm_size        = "Standard_B2s"    # Small/cheap
vsphere_vm_count     = 1
vsphere_cluster      = "Dev-Cluster"
azure_location       = "westeurope"
```

**Azure DevOps:**
- No approval required
- Runs on any push to feature branches

### Staging Environment

```hcl
# terraform/environments/staging.tfvars
environment          = "staging"
azure_vm_count       = 2
azure_vm_size        = "Standard_D2s_v3" # Medium
vsphere_vm_count     = 2
vsphere_cluster      = "Staging-Cluster"
```

**Azure DevOps:**
- Manual approval (optional)
- Runs on push to staging branch

### Production Environment

```hcl
# terraform/environments/prod.tfvars
environment          = "prod"
azure_vm_count       = 3
azure_vm_size        = "Standard_D4s_v3" # Large
vsphere_vm_count     = 3
vsphere_cluster      = "Prod-Cluster"
```

**Azure DevOps:**
- Manual approval (required)
- Runs only on push to main branch
- Additional monitoring and backups

---

## 11. Validation Checklist

After completing all changes, validate:

```bash
# Terraform validation
cd infrastructure/terraform
terraform validate
terraform fmt -check -recursive

# Ansible validation
cd ../ansible
ansible-lint .
ansible-playbook site.yml --syntax-check -i inventory/

# Check no secrets in git
git diff --cached | grep -i password
git diff --cached | grep -i secret
```

---

## 12. Common Mistakes to Avoid

❌ **DON'T:**
- Commit secrets/passwords to Git
- Use same vCenter cluster for dev and prod
- Skip backend configuration
- Leave default variable values unchanged
- Mix environment variables between environments

✅ **DO:**
- Store all secrets in Key Vault
- Use separate clusters per environment
- Initialize Terraform backend
- Override all "CHANGE:" sections
- Use environment-specific tfvars files
- Tag all resources for cost tracking

---

## Support

For issues specific to your setup:
1. Check `infrastructure/docs/runbooks/bootstrap.md`
2. Review wiki: `wiki/Getting-Started.md`
3. Refer to troubleshooting: `wiki/Troubleshooting.md`
