# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  variables.tf — ALL input variable declarations                             ║
# ║  Values come from: environments/*.tfvars, env vars, or command line (-e)    ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── GENERAL ──────────────────────────────────────────────────────────────────

variable "environment" {
  type        = string                        # Must be a string
  description = "Environment name: dev, staging, or prod"
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be dev, staging, or prod."
  }
}

variable "project_name" {
  type        = string
  description = "Project name — used as prefix for all resource names"
  default     = "hybrid"                      # CHANGE: your project/company short name
}

# ─── KEY VAULT ────────────────────────────────────────────────────────────────

variable "key_vault_name" {
  type        = string
  description = "Name of the Azure Key Vault holding all secrets"
  default     = "kv-automation-prod"           # CHANGE: your Key Vault name
}

variable "key_vault_rg" {
  type        = string
  description = "Resource group containing the Key Vault"
  default     = "rg-automation"                # CHANGE: your automation resource group
}

# ─── VSPHERE / VMWARE ────────────────────────────────────────────────────────

variable "vsphere_server" {
  type        = string
  description = "vCenter Server FQDN or IP address"
  default     = "vcenter.corp.local"           # CHANGE: your vCenter address
}

variable "vsphere_user" {
  type        = string
  description = "vCenter service account username"
  default     = "svc-terraform@vsphere.local"  # CHANGE: your service account
  # DO NOT use administrator@vsphere.local — create a dedicated service account
  # with minimum permissions: read datacenter + create/modify/delete VMs in target folders
}

variable "vsphere_allow_unverified" {
  type        = bool
  description = "Allow self-signed SSL certs on vCenter. Set false in production."
  default     = false
}

variable "vsphere_datacenter" {
  type        = string
  description = "Name of the vSphere datacenter"
  default     = "DC01"                         # CHANGE: your datacenter name
}

variable "vsphere_cluster" {
  type        = string
  description = "Name of the vSphere compute cluster"
  # No default — must be set per environment in tfvars
  # (dev cluster ≠ prod cluster)
}

variable "vsphere_datastore" {
  type        = string
  description = "Name of the datastore for VM disks"
  default     = "SAN-Datastore01"              # CHANGE: your datastore name
}

variable "vsphere_network" {
  type        = string
  description = "Name of the VM network / port group in vCenter"
  default     = "VM Network"                   # CHANGE: your network name
}

variable "vsphere_template" {
  type        = string
  description = "Name of the VM template to clone from"
  default     = "ubuntu22-template"            # CHANGE: your template name
  # The template must have:
  # 1. VMware Tools installed (for guest customization)
  # 2. SSH public key of Ansible service account in authorized_keys
  # 3. Python 3 installed (Ansible requirement)
  # 4. open-vm-tools package
}

variable "vsphere_folder" {
  type        = string
  description = "vSphere folder path for VMs (must exist in vCenter)"
  default     = "/DC01/vm/Terraform-Managed"   # CHANGE: your folder path
}

# ─── VSPHERE VM SETTINGS ─────────────────────────────────────────────────────

variable "vsphere_vm_count" {
  type        = number
  description = "Number of VMware VMs to create"
  default     = 1
}

variable "vsphere_vm_cpu" {
  type        = number
  description = "Number of vCPUs per VMware VM"
  default     = 2
}

variable "vsphere_vm_memory_mb" {
  type        = number
  description = "RAM in MB per VMware VM"
  default     = 4096
}

variable "vsphere_vm_name_prefix" {
  type        = string
  description = "Prefix for VMware VM names (e.g. web → web-01, web-02)"
  default     = "vm"
}

variable "vsphere_vm_ip_base" {
  type        = string
  description = "Base IP address for VMware VMs (last octet incremented per VM)"
  default     = "192.168.10.50"                # CHANGE: your IP range
  # VM 1 = .50, VM 2 = .51, etc.
}

variable "vsphere_vm_gateway" {
  type        = string
  description = "Default gateway for VMware VMs"
  default     = "192.168.10.1"                 # CHANGE: your gateway
}

variable "vsphere_vm_netmask" {
  type        = number
  description = "Subnet mask in CIDR notation"
  default     = 24                             # = 255.255.255.0
}

variable "vsphere_vm_dns" {
  type        = list(string)
  description = "DNS servers for VMware VMs"
  default     = ["192.168.10.10", "8.8.8.8"]  # CHANGE: your DNS servers
}

variable "vsphere_vm_domain" {
  type        = string
  description = "DNS domain for VMware VMs"
  default     = "corp.local"                   # CHANGE: your domain
}

# ─── AZURE ────────────────────────────────────────────────────────────────────

variable "azure_location" {
  type        = string
  description = "Azure region for all resources"
  default     = "westeurope"                   # CHANGE: your preferred Azure region
}

variable "azure_vm_count" {
  type        = number
  description = "Number of Azure VMs to create"
  default     = 1
}

variable "azure_vm_size" {
  type        = string
  description = "Azure VM size (SKU)"
  default     = "Standard_B2s"                 # CHANGE: per environment in tfvars
}

variable "azure_vm_admin_user" {
  type        = string
  description = "Admin username for Azure Linux VMs"
  default     = "azureuser"                    # CHANGE: your preferred admin username
}

variable "azure_vm_ssh_public_key_path" {
  type        = string
  description = "Path to SSH public key for Azure VMs (on the build agent)"
  default     = "~/.ssh/ansible_id_rsa.pub"    # CHANGE: path on your agent
}

variable "azure_vnet_address_space" {
  type        = list(string)
  description = "Address space for the Azure Virtual Network"
  default     = ["10.0.0.0/16"]               # CHANGE: must not conflict with on-prem
}

variable "azure_subnet_web_prefix" {
  type        = list(string)
  description = "Subnet CIDR for web-tier VMs"
  default     = ["10.0.1.0/24"]
}

variable "azure_subnet_db_prefix" {
  type        = list(string)
  description = "Subnet CIDR for database-tier VMs"
  default     = ["10.0.2.0/24"]
}

# ─── AZURE ARC ────────────────────────────────────────────────────────────────

variable "arc_resource_group" {
  type        = string
  description = "Resource group where Arc machine objects are registered"
  default     = "rg-arc-machines"              # CHANGE: your Arc resource group
}

variable "arc_sp_id" {
  type        = string
  description = "Service Principal client ID for Arc onboarding"
  default     = ""                             # CHANGE: set in tfvars or env var
}

# ─── TAGS ─────────────────────────────────────────────────────────────────────
# Tags are applied to every Azure resource for cost tracking and organization.

variable "common_tags" {
  type        = map(string)
  description = "Tags applied to all Azure resources"
  default = {
    ManagedBy   = "Terraform"                  # Shows this was created by automation
    Project     = "hybrid-automation"           # CHANGE: your project name
    Owner       = "infra-team"                  # CHANGE: your team name
    CostCenter  = "IT-001"                      # CHANGE: your cost center code
  }
}
