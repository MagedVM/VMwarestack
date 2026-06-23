# Terraform Guide

This guide covers the Terraform configuration for provisioning infrastructure on Azure and VMware vSphere.

## Directory Structure

```
terraform/
├── main.tf              # Root module - orchestrates all resources
├── variables.tf         # Input variable declarations
├── outputs.tf           # Output values for Ansible/pipelines
├── providers.tf         # Provider configurations
├── versions.tf          # Version constraints
├── modules/
│   ├── azure-network/   # VNet, subnets, NSGs
│   ├── azure-vm/        # Azure Linux VMs
│   └── vsphere-vm/      # VMware VMs
└── environments/
    ├── dev.tfvars       # Development values
    └── prod.tfvars      # Production values
```

## Providers

Two providers are configured:

### Azure Provider (`azurerm`)
```hcl
provider "azurerm" {
  features {}
  # Authenticates via environment variables:
  # ARM_CLIENT_ID, ARM_CLIENT_SECRET, ARM_TENANT_ID, ARM_SUBSCRIPTION_ID
}
```

### vSphere Provider (`vsphere`)
```hcl
provider "vsphere" {
  vsphere_server       = var.vsphere_server
  user                 = var.vsphere_user
  password             = data.azurerm_key_vault_secret.vcenter_password.value
  allow_unverified_ssl = var.vsphere_allow_unverified
}
```

## Modules

### azure-network

Creates the network foundation in Azure:

| Resource | Purpose |
|----------|---------|
| Virtual Network | Address space for all Azure resources |
| Web Subnet | Tier for web/app servers |
| DB Subnet | Tier for database servers |
| Network Security Groups | Firewall rules per subnet |

**Inputs:**
```hcl
module "azure_network" {
  source              = "./modules/azure-network"
  resource_group_name = azurerm_resource_group.main.name
  location            = var.azure_location
  name_prefix         = local.name_prefix
  vnet_address_space  = var.azure_vnet_address_space   # ["10.0.0.0/16"]
  web_subnet_prefix   = var.azure_subnet_web_prefix    # ["10.0.1.0/24"]
  db_subnet_prefix    = var.azure_subnet_db_prefix     # ["10.0.2.0/24"]
  tags                = local.all_tags
}
```

**Outputs:**
- `vnet_id` - Virtual Network resource ID
- `web_subnet_id` - Web subnet ID (used by VM module)
- `db_subnet_id` - Database subnet ID

### azure-vm

Creates Linux VMs in Azure:

| Resource | Purpose |
|----------|---------|
| Network Interface | Connects VM to subnet |
| Public IP (optional) | External access |
| Linux Virtual Machine | Compute instance |

**Inputs:**
```hcl
module "azure_vm" {
  source              = "./modules/azure-vm"
  vm_count            = var.azure_vm_count       # 1 for dev, 3 for prod
  resource_group_name = azurerm_resource_group.main.name
  location            = var.azure_location
  name_prefix         = local.name_prefix
  vm_size             = var.azure_vm_size        # Standard_B2s
  admin_username      = var.azure_vm_admin_user
  ssh_public_key_path = var.azure_vm_ssh_public_key_path
  subnet_id           = module.azure_network.web_subnet_id
  tags                = local.all_tags
}
```

**Outputs:**
- `vm_ids` - List of VM resource IDs
- `vm_private_ips` - Private IP addresses
- `vm_public_ips` - Public IP addresses (if enabled)

### vsphere-vm

Creates VMs in VMware vSphere by cloning a template:

| Resource | Purpose |
|----------|---------|
| vsphere_virtual_machine | VM cloned from template |
| Guest Customization | Network config, hostname |

**Inputs:**
```hcl
module "vsphere_vm" {
  source       = "./modules/vsphere-vm"
  vm_count     = var.vsphere_vm_count
  datacenter   = var.vsphere_datacenter
  cluster      = var.vsphere_cluster
  datastore    = var.vsphere_datastore
  network      = var.vsphere_network
  template     = var.vsphere_template    # ubuntu22-template
  folder       = var.vsphere_folder
  name_prefix  = "${local.name_prefix}-vm"
  num_cpus     = var.vsphere_vm_cpu
  memory_mb    = var.vsphere_vm_memory_mb
  ip_base      = var.vsphere_vm_ip_base  # 192.168.10.50
  gateway      = var.vsphere_vm_gateway
  netmask      = var.vsphere_vm_netmask
  dns_servers  = var.vsphere_vm_dns
  domain       = var.vsphere_vm_domain
}
```

**Outputs:**
- `vm_names` - List of VM names
- `vm_ips` - List of IP addresses

## State Management

Terraform state is stored remotely in Azure Blob Storage:

```hcl
terraform {
  backend "azurerm" {
    resource_group_name  = "rg-automation"
    storage_account_name = "stterraformstateXXXXX"
    container_name       = "tfstate"
    key                  = "prod/terraform.tfstate"
  }
}
```

### Workspaces

Each environment uses a separate workspace:
- `terraform workspace select dev`
- `terraform workspace select staging`
- `terraform workspace select prod`

Workspaces provide isolated state files within the same backend.

## Variables

### Environment-Specific (tfvars)

**dev.tfvars:**
```hcl
environment       = "dev"
azure_vm_count    = 1
azure_vm_size     = "Standard_B2s"
vsphere_vm_count  = 1
vsphere_cluster   = "Dev-Cluster"
```

**prod.tfvars:**
```hcl
environment       = "prod"
azure_vm_count    = 3
azure_vm_size     = "Standard_D4s_v3"
vsphere_vm_count  = 3
vsphere_cluster   = "Prod-Cluster"
```

### Secrets (from Key Vault)

```hcl
data "azurerm_key_vault" "main" {
  name                = var.key_vault_name
  resource_group_name = var.key_vault_rg
}

data "azurerm_key_vault_secret" "vcenter_password" {
  name         = "vcenter-password"
  key_vault_id = data.azurerm_key_vault.main.id
}
```

## Common Operations

### Initialize
```bash
terraform init \
  -backend-config="resource_group_name=rg-automation" \
  -backend-config="storage_account_name=$STORAGE_NAME" \
  -backend-config="container_name=tfstate" \
  -backend-config="key=dev/terraform.tfstate"
```

### Plan
```bash
terraform plan -var-file=environments/dev.tfvars -out=tfplan
```

### Apply
```bash
terraform apply tfplan
```

### Destroy (use with caution)
```bash
terraform destroy -var-file=environments/dev.tfvars
```

### Import Existing Resources
```bash
terraform import module.azure_vm.azurerm_linux_virtual_machine.vm[0] \
  /subscriptions/.../resourceGroups/.../providers/Microsoft.Compute/virtualMachines/vm-name
```

## Outputs for Ansible

After `terraform apply`, outputs are used by Ansible:

```bash
# Export as JSON
terraform output -json > tf_outputs.json

# Get specific output
terraform output -raw vmware_vm_ips
```

The pipeline automatically passes these outputs to the Ansible stage.

## Best Practices

1. **Always run plan before apply** - Review changes carefully
2. **Use workspaces** - Isolate environments
3. **Tag everything** - Enable cost tracking and filtering
4. **Lock state** - Azure backend handles this automatically
5. **Never commit secrets** - Use Key Vault data sources
6. **Module versioning** - Consider versioning modules for stability

## Next Steps

- [Ansible Guide](Ansible-Guide.md) - Configure provisioned infrastructure
- [Pipeline Reference](Pipeline-Reference.md) - Automated deployments
