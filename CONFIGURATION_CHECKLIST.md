# Quick Reference: All "CHANGE:" Locations

Use this as a checklist to find every line that requires customization.

## Files & Lines to Update

### 1. Terraform Variables
**File:** `infrastructure/terraform/variables.tf`

```
Line ~19-20:   project_name default              → "hybrid" → YOUR_PROJECT
Line ~28-29:   key_vault_name default            → "kv-automation-prod" → YOUR_VAULT
Line ~34-35:   key_vault_rg default              → "rg-automation" → YOUR_RG

Line ~42-43:   vsphere_server default            → "vcenter.corp.local" → YOUR_VCENTER
Line ~47-50:   vsphere_user default              → "svc-terraform@vsphere.local" → YOUR_ACCOUNT
Line ~62-63:   vsphere_datacenter default        → "DC01" → YOUR_DATACENTER
Line ~75-76:   vsphere_cluster                   → (no default) → MUST SET IN TFVARS
Line ~82-83:   vsphere_datastore default         → "SAN-Datastore01" → YOUR_DATASTORE
Line ~88-89:   vsphere_network default           → "VM Network" → YOUR_PORTGROUP
Line ~94-97:   vsphere_template default          → "ubuntu22-template" → YOUR_TEMPLATE
Line ~103-104: vsphere_folder default            → "/DC01/vm/Terraform-Managed" → YOUR_FOLDER
Line ~137-150: vsphere_vm_ip_base/gateway/dns    → YOUR_NETWORK_VALUES
Line ~164-165: azure_location default            → "westeurope" → YOUR_REGION
Line ~183-188: azure_vm_size default             → "Standard_B2s" → ENVIRONMENT_SIZE
Line ~193-195: azure_vm_ssh_public_key_path      → "~/.ssh/ansible_id_rsa.pub" → YOUR_KEY_PATH
Line ~209-213: azure_vnet_address_space          → ["10.0.0.0/16"] → YOUR_VNET_CIDR
Line ~228-235: common_tags                       → YOUR_TAGS (Project, Owner, CostCenter)
```

### 2. Terraform Environment Files
**Files:** `infrastructure/terraform/environments/dev.tfvars` and `prod.tfvars`

```
Must create/update:
  - environments/dev.tfvars          → environment values for DEV
  - environments/prod.tfvars         → environment values for PROD
  - environments/staging.tfvars      → (optional) for STAGING
```

**Each file should override:**
- `environment`
- `azure_vm_count`
- `azure_vm_size`
- `vsphere_vm_count`
- `vsphere_cluster`

### 3. Terraform Main Module
**File:** `infrastructure/terraform/main.tf`

```
Lines 102-123:  null_resource "arc_onboard" (commented out)
                UNCOMMENT if using Terraform for Arc onboarding (not recommended)
                Line 109: private_key = file("~/.ssh/ansible_id_rsa")
                Line 116-121: Arc credentials
```

### 4. Ansible Group Variables
**File:** `infrastructure/ansible/group_vars/all.yml`

```
Line ~2:        timezone: "UTC"                   → YOUR_TIMEZONE
Line ~3:        ntp_servers:                      → YOUR_NTP_SERVERS
Line ~4:        dns_search_domains:               → YOUR_DNS_DOMAINS
Line ~5:        ansible_service_user: "ansible"  → YOUR_ANSIBLE_USER

Line ~13-17:    Arc variables (ARC_TENANT_ID, etc.) → ENV_VAR_NAMES
Line ~18:       arc_resource_group                → "rg-arc-machines" → YOUR_ARC_RG
Line ~19:       arc_location: "westeurope"        → YOUR_REGION
```

### 5. Ansible Inventory: Azure
**File:** `infrastructure/ansible/inventory/azure.yml`

```
Line ~4:        include_vm_resource_groups:
                - "rg-prod-*"                     → YOUR_RG_PATTERN_PROD
                - "rg-dev-*"                      → YOUR_RG_PATTERN_DEV
```

### 6. Ansible Inventory: VMware
**File:** `infrastructure/ansible/inventory/vmware.yml`

```
Line ~3:        hostname: {{ lookup('env', 'VCENTER_HOST') }}     → ENV_VAR_NAME
Line ~4:        username: {{ lookup('env', 'VCENTER_USER') }}     → ENV_VAR_NAME
Line ~5:        password: {{ lookup('env', 'VCENTER_PASS') }}     → ENV_VAR_NAME
Line ~7:        validate_certs: false                             → true (in PROD)
```

### 7. Ansible Roles: common
**File:** `infrastructure/ansible/roles/common/tasks/main.yml`

```
Line ~20:       dest: /etc/chrony/chrony.conf    → /etc/chrony.conf (RHEL)
Line ~29:       name: chronyd                     → chrony (some distros)
Line ~XX:       groups: sudo                      → wheel (RHEL/CentOS)
```

### 8. Ansible Roles: firewall
**File:** `infrastructure/ansible/roles/firewall/defaults/main.yml`

```
Comment:        "# CHANGE: add your application ports per role:"
                Add any custom ports per environment
```

### 9. Ansible Roles: nginx_vhost
**File:** `infrastructure/ansible/roles/nginx_vhost/defaults/main.yml`

```
Line ~1:        nginx_port: 80                    → 8080 (or non-standard)
Line ~2:        nginx_server_name: "example.com" → YOUR_DOMAIN
Line ~3:        nginx_user: "www-data"            → nginx (on RHEL)
Line ~4-5:      nginx_ssl_cert/key paths         → YOUR_SSL_PATHS
```

### 10. Azure DevOps Pipeline
**File:** `infrastructure/azure-pipelines.yml`

```
Line ~36:       - group: kv-secrets               → YOUR_VARIABLE_GROUP_NAME
Line ~38:       value: prod                       → dev | staging | prod
Line ~51:       name: self-hosted-infra           → YOUR_POOL_NAME

Line ~82-85:    ARM_CLIENT_ID etc.                → YOUR_SECRET_NAMES_IN_VAULT
Line ~176:      environment: prod                 → YOUR_ADO_ENVIRONMENT_NAME
Line ~265-306:  All $(variable-names)             → MATCH_YOUR_KEY_VAULT_SECRET_NAMES
```

### 11. Bootstrap Runbook
**File:** `infrastructure/docs/runbooks/bootstrap.md`

```
Line ~8:        --location westeurope             → YOUR_REGION
Line ~22-23:    --name kv-automation-prod         → UNIQUE_KEYVAULT_NAME
Line ~27:       scopes /subscriptions/<id>        → YOUR_SUBSCRIPTION_ID
Line ~34-38:    All secret names and values       → YOUR_ACTUAL_VALUES
Line ~42-45:    VM template setup                 → YOUR_SETUP_STEPS
```

---

## Quick Customization Order

Follow this order for fastest setup:

### Phase 1: Azure Foundation (One-time)
1. [ ] `bootstrap.md` - Create Azure resources
2. [ ] Add all secrets to Key Vault

### Phase 2: Terraform Configuration
3. [ ] `variables.tf` - Update all defaults
4. [ ] Create `environments/dev.tfvars`
5. [ ] Create `environments/prod.tfvars`
6. [ ] (Optional) Create `environments/staging.tfvars`

### Phase 3: Ansible Configuration
7. [ ] `group_vars/all.yml` - Update environment values
8. [ ] `inventory/azure.yml` - Set RG patterns
9. [ ] `inventory/vmware.yml` - Set vCenter connection
10. [ ] Role defaults - Review each role for changes

### Phase 4: Pipeline Configuration
11. [ ] `azure-pipelines.yml` - Update pool name, variable group
12. [ ] Create ADO variable group linked to Key Vault
13. [ ] Create ADO environments (dev, staging, prod)

---

## Environment-Specific Overrides

| Item | Dev | Staging | Prod |
|------|-----|---------|------|
| VM Count | 1 | 2 | 3+ |
| VM Size | B2s | D2s_v3 | D4s_v3 |
| Cluster | Dev-Cluster | Staging-Cluster | Prod-Cluster |
| Region | westeurope | westeurope | westeurope |
| Approval | No | Optional | Yes |
| Monitoring | Basic | Standard | Full |

---

## Validation Commands

```bash
# Find all CHANGE markers
grep -r "CHANGE:" infrastructure/ --include="*.tf" --include="*.yml" --include="*.md"

# Check for uncommitted secrets
git diff --cached | grep -i password
git diff --cached | grep -i secret

# Validate Terraform
cd infrastructure/terraform
terraform validate
terraform fmt -check -recursive

# Validate Ansible
cd ../ansible
ansible-lint .
ansible-playbook site.yml --syntax-check -i inventory/
```

---

## Critical: Never Commit These

```
❌ Passwords
❌ Private keys
❌ API secrets
❌ Service principal secrets
❌ vCenter credentials
❌ SSH keys

✅ Use Key Vault for all secrets
✅ Reference via environment variables
✅ Store Key Vault names in code
```

---

## See Also

- `ENVIRONMENT_SETUP.md` - Detailed configuration guide
- `infrastructure/README.md` - Project overview
- `wiki/Getting-Started.md` - Step-by-step setup
- `infrastructure/docs/runbooks/bootstrap.md` - Azure setup
