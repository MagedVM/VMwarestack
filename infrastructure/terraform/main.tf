# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  main.tf — Orchestrates all modules, creates the actual infrastructure      ║
# ║  This file is the "glue" — it calls reusable modules with environment       ║
# ║  specific variables and wires their outputs together.                        ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── LOCAL VALUES ─────────────────────────────────────────────────────────────
# Computed values used throughout this file. Keeps things DRY.
locals {
  # Merge per-resource tags with common tags
  # Every Azure resource gets: Environment + all common_tags
  all_tags = merge(var.common_tags, {
    Environment = var.environment              # dev / staging / prod
  })

  # Naming convention: {project}-{resource}-{env}
  # Example: hybrid-rg-prod, hybrid-vnet-dev
  name_prefix = "${var.project_name}-${var.environment}"
}

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  AZURE RESOURCES                                                            ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── Resource Group ──────────────────────────────────────────────────────────
# Every Azure resource lives in a Resource Group.
# One RG per environment keeps things organized.
resource "azurerm_resource_group" "main" {
  name     = "${local.name_prefix}-rg"         # e.g. hybrid-prod-rg
  location = var.azure_location                 # e.g. westeurope
  tags     = local.all_tags
}

# ─── Azure Networking (module) ───────────────────────────────────────────────
# Creates VNet + subnets + NSGs. Wrapped in a module for reusability.
module "azure_network" {
  source = "./modules/azure-network"           # Path to the module directory

  # Pass variables into the module
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  name_prefix         = local.name_prefix
  vnet_address_space  = var.azure_vnet_address_space
  web_subnet_prefix   = var.azure_subnet_web_prefix
  db_subnet_prefix    = var.azure_subnet_db_prefix
  tags                = local.all_tags
}

# ─── Azure VMs (module) ─────────────────────────────────────────────────────
# Creates Linux VMs in the web subnet. Count controlled by azure_vm_count.
module "azure_vm" {
  source = "./modules/azure-vm"

  # How many VMs to create (from tfvars: 1 for dev, 3 for prod)
  vm_count            = var.azure_vm_count
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  name_prefix         = local.name_prefix
  vm_size             = var.azure_vm_size
  admin_username      = var.azure_vm_admin_user
  ssh_public_key_path = var.azure_vm_ssh_public_key_path
  subnet_id           = module.azure_network.web_subnet_id  # Output from network module
  tags                = local.all_tags
}

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  VMWARE RESOURCES                                                           ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── VMware VMs (module) ─────────────────────────────────────────────────────
# Creates VMs on-premises by cloning a template in vCenter.
module "vsphere_vm" {
  source = "./modules/vsphere-vm"

  vm_count       = var.vsphere_vm_count
  datacenter     = var.vsphere_datacenter
  cluster        = var.vsphere_cluster
  datastore      = var.vsphere_datastore
  network        = var.vsphere_network
  template       = var.vsphere_template
  folder         = var.vsphere_folder
  name_prefix    = "${local.name_prefix}-vm"
  num_cpus       = var.vsphere_vm_cpu
  memory_mb      = var.vsphere_vm_memory_mb
  ip_base        = var.vsphere_vm_ip_base
  gateway        = var.vsphere_vm_gateway
  netmask        = var.vsphere_vm_netmask
  dns_servers    = var.vsphere_vm_dns
  domain         = var.vsphere_vm_domain
}

# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  AZURE ARC ONBOARDING (optional — can also be done via Ansible)             ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# This null_resource runs AFTER VMware VMs are created.
# It SSHes into each new VM and installs the Azure Arc agent.
# ALTERNATIVE: skip this and use the Ansible arc_onboard role instead
# (recommended — it's idempotent and has better error handling).
# Uncomment if you prefer Terraform-based onboarding:

# resource "null_resource" "arc_onboard" {
#   count      = var.vsphere_vm_count
#   depends_on = [module.vsphere_vm]
#
#   connection {
#     type        = "ssh"
#     host        = module.vsphere_vm.vm_ips[count.index]
#     user        = "ansible"                    # CHANGE: your SSH user
#     private_key = file("~/.ssh/ansible_id_rsa")
#   }
#
#   provisioner "remote-exec" {
#     inline = [
#       "curl -sL https://aka.ms/azcmagent-linux | sudo bash",
#       "sudo azcmagent connect \\",
#       "  --resource-group '${var.arc_resource_group}' \\",
#       "  --tenant-id '${data.azurerm_key_vault_secret.arc_sp_secret.value}' \\",
#       "  --location '${var.azure_location}' \\",
#       "  --subscription-id '${var.azure_subscription_id}'"
#     ]
#   }
# }
