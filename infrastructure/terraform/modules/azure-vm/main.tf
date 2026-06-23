# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  modules/azure-vm/main.tf — Reusable Azure Linux VM module                  ║
# ║  Creates N Linux VMs with NICs in the specified subnet.                     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── VARIABLES ────────────────────────────────────────────────────────────────

variable "vm_count"            { type = number }
variable "resource_group_name" { type = string }
variable "location"            { type = string }
variable "name_prefix"         { type = string }
variable "vm_size"             { type = string }
variable "admin_username"      { type = string }
variable "ssh_public_key_path" { type = string }
variable "subnet_id"           { type = string }
variable "tags"                { type = map(string) }

# ─── NETWORK INTERFACE ──────────────────────────────────────────────────────
# Every Azure VM needs a NIC. The NIC connects the VM to a subnet.

resource "azurerm_network_interface" "nic" {
  count               = var.vm_count
  # Name: hybrid-prod-nic-01, hybrid-prod-nic-02, etc.
  name                = format("${var.name_prefix}-nic-%02d", count.index + 1)
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  ip_configuration {
    name                          = "internal"       # Internal name — can be anything
    subnet_id                     = var.subnet_id    # Which subnet to place the NIC in
    private_ip_address_allocation = "Dynamic"        # Azure assigns IP from subnet range
    # Use "Static" + private_ip_address = "10.0.1.x" if you need fixed IPs
  }
}

# ─── LINUX VIRTUAL MACHINE ──────────────────────────────────────────────────

resource "azurerm_linux_virtual_machine" "vm" {
  count               = var.vm_count
  name                = format("${var.name_prefix}-vm-%02d", count.index + 1)
  resource_group_name = var.resource_group_name
  location            = var.location
  size                = var.vm_size                  # CHANGE: per env (B2s for dev, D4s for prod)
  admin_username      = var.admin_username           # SSH login user
  tags                = var.tags

  # Connect this VM to the NIC we created above.
  # count.index ensures VM-01 gets NIC-01, VM-02 gets NIC-02, etc.
  network_interface_ids = [azurerm_network_interface.nic[count.index].id]

  # SSH key authentication — NO passwords.
  # The public key is read from a file on the build agent.
  # This same key pair should be used by Ansible for SSH access.
  admin_ssh_key {
    username   = var.admin_username
    public_key = file(var.ssh_public_key_path)       # CHANGE: path on your agent
  }

  # Disable password authentication entirely — SSH keys only
  disable_password_authentication = true

  # ── OS Disk ────────────────────────────────────────────────
  os_disk {
    name                 = format("${var.name_prefix}-osdisk-%02d", count.index + 1)
    caching              = "ReadWrite"               # Cache reads and writes (default)
    storage_account_type = "Premium_LRS"             # Premium SSD — fast, local redundancy
    # Options: Standard_LRS (HDD), StandardSSD_LRS, Premium_LRS
    # CHANGE: use Standard_LRS for dev to save cost
    disk_size_gb         = 30                         # CHANGE: default is 30GB, increase if needed
  }

  # ── OS Image ───────────────────────────────────────────────
  # This defines which marketplace image to deploy.
  # Run `az vm image list --all --publisher Canonical --offer ubuntu` to find others.
  source_image_reference {
    publisher = "Canonical"                          # Ubuntu publisher
    offer     = "0001-com-ubuntu-server-jammy"       # Ubuntu 22.04 LTS
    sku       = "22_04-lts"                          # CHANGE: or "24_04-lts" for Ubuntu 24.04
    version   = "latest"                             # Always get latest patch
  }

  # ── Boot Diagnostics ──────────────────────────────────────
  # Stores serial console output — useful for debugging boot failures.
  # Using managed storage (no separate storage account needed).
  boot_diagnostics {
    # Empty block = use managed storage account (simplest option)
  }

  # ── Identity ──────────────────────────────────────────────
  # System-assigned managed identity lets the VM authenticate to Azure
  # services (Key Vault, Storage) without storing credentials inside the VM.
  identity {
    type = "SystemAssigned"
  }
}

# ─── OUTPUTS ─────────────────────────────────────────────────────────────────

output "private_ips" {
  description = "Private IP addresses of created Azure VMs"
  value       = azurerm_network_interface.nic[*].private_ip_address
}

output "vm_names" {
  description = "Names of created Azure VMs"
  value       = azurerm_linux_virtual_machine.vm[*].name
}

output "vm_ids" {
  description = "Azure resource IDs of created VMs"
  value       = azurerm_linux_virtual_machine.vm[*].id
}

output "identity_principal_ids" {
  description = "Managed identity principal IDs (for RBAC assignments)"
  value       = azurerm_linux_virtual_machine.vm[*].identity[0].principal_id
}
