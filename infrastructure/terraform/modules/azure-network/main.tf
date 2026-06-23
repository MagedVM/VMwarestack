# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  modules/azure-network/main.tf — VNet + Subnets + NSGs                      ║
# ║  Creates the network foundation that Azure VMs plug into.                   ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

variable "resource_group_name" { type = string }
variable "location"            { type = string }
variable "name_prefix"         { type = string }
variable "vnet_address_space"  { type = list(string) }  # e.g. ["10.0.0.0/16"]
variable "web_subnet_prefix"   { type = list(string) }  # e.g. ["10.0.1.0/24"]
variable "db_subnet_prefix"    { type = list(string) }  # e.g. ["10.0.2.0/24"]
variable "tags"                { type = map(string) }

# ─── VIRTUAL NETWORK ────────────────────────────────────────────────────────
# The VNet is the isolated network in Azure. All subnets live inside it.
# CHANGE: address_space must NOT overlap with your on-prem network
# if you plan to set up VPN or ExpressRoute between them.
resource "azurerm_virtual_network" "vnet" {
  name                = "${var.name_prefix}-vnet"
  address_space       = var.vnet_address_space       # CHANGE: e.g. ["10.0.0.0/16"]
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

# ─── WEB SUBNET ─────────────────────────────────────────────────────────────
# Subnet for web-tier VMs (nginx, app servers).
resource "azurerm_subnet" "web" {
  name                 = "${var.name_prefix}-snet-web"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = var.web_subnet_prefix       # CHANGE: e.g. ["10.0.1.0/24"]
}

# ─── DB SUBNET ──────────────────────────────────────────────────────────────
# Subnet for database-tier VMs (separated for security).
resource "azurerm_subnet" "db" {
  name                 = "${var.name_prefix}-snet-db"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = var.db_subnet_prefix        # CHANGE: e.g. ["10.0.2.0/24"]
}

# ─── NETWORK SECURITY GROUP (WEB) ──────────────────────────────────────────
# NSG = firewall rules. Controls inbound/outbound traffic to the web subnet.
resource "azurerm_network_security_group" "web_nsg" {
  name                = "${var.name_prefix}-nsg-web"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  # Allow SSH from your trusted IP ranges only.
  # NEVER use 0.0.0.0/0 (any source) for SSH in production!
  security_rule {
    name                       = "AllowSSH"
    priority                   = 100                 # Lower number = higher priority
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"                 # Any source port
    destination_port_range     = "22"                # SSH port
    source_address_prefix      = "10.0.0.0/8"       # CHANGE: your trusted CIDR (VPN, jump host)
    destination_address_prefix = "*"
  }

  # Allow HTTP traffic from anywhere (public web access).
  security_rule {
    name                       = "AllowHTTP"
    priority                   = 200
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "*"                 # Public access — adjust if internal only
    destination_address_prefix = "*"
  }

  # Allow HTTPS traffic from anywhere.
  security_rule {
    name                       = "AllowHTTPS"
    priority                   = 210
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

# ─── ASSOCIATE NSG WITH SUBNET ──────────────────────────────────────────────
# Attaches the NSG to the web subnet. All VMs in this subnet inherit these rules.
resource "azurerm_subnet_network_security_group_association" "web" {
  subnet_id                 = azurerm_subnet.web.id
  network_security_group_id = azurerm_network_security_group.web_nsg.id
}

# ─── OUTPUTS ─────────────────────────────────────────────────────────────────

output "vnet_id" {
  value = azurerm_virtual_network.vnet.id
}

output "web_subnet_id" {
  description = "ID of the web subnet — used by the azure-vm module"
  value       = azurerm_subnet.web.id
}

output "db_subnet_id" {
  description = "ID of the DB subnet"
  value       = azurerm_subnet.db.id
}
