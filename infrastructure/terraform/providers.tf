# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  providers.tf — Configure HOW Terraform authenticates to VMware and Azure   ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── AZURE PROVIDER ──────────────────────────────────────────────────────────
# Authenticates using environment variables set by the pipeline:
#   ARM_CLIENT_ID, ARM_CLIENT_SECRET, ARM_TENANT_ID, ARM_SUBSCRIPTION_ID
# When these env vars are set, the provider auto-detects them — no need
# to hardcode client_id/secret here.
# For local dev: run `az login` and the provider uses your CLI session instead.
provider "azurerm" {
  features {
    # Prevent accidental permanent deletion of Key Vault
    key_vault {
      purge_soft_delete_on_destroy = false    # Keep soft-deleted vaults recoverable
    }
    # Prevent accidental permanent deletion of Resource Groups
    resource_group {
      prevent_deletion_if_contains_resources = true  # Safety net
    }
  }
  # If you need to pin to a specific subscription (optional):
  # subscription_id = var.azure_subscription_id      # CHANGE: uncomment if needed
}

# ─── AZURE AD PROVIDER ──────────────────────────────────────────────────────
# Uses the same ARM_* environment variables as azurerm.
# Needed only if you manage Azure AD objects (service principals, groups).
provider "azuread" {
  # Inherits authentication from ARM_* env vars automatically
}

# ─── VSPHERE PROVIDER ───────────────────────────────────────────────────────
# Connects to your on-premises VMware vCenter Server.
# The password is pulled from Azure Key Vault (see data sources below)
# so it never appears in code or tfvars files.
provider "vsphere" {
  user                 = var.vsphere_user               # Service account username
  password             = data.azurerm_key_vault_secret.vcenter_pass.value  # From Key Vault!
  vsphere_server       = var.vsphere_server             # vCenter FQDN or IP
  allow_unverified_ssl = var.vsphere_allow_unverified    # true only for lab/dev
  # In production: set allow_unverified_ssl = false and install the vCenter
  # CA certificate on the machine running Terraform.
}

# ─── KEY VAULT DATA SOURCES ─────────────────────────────────────────────────
# Read secrets from Azure Key Vault at plan time.
# This is the recommended pattern: secrets live in Key Vault, not in code.

# First, reference the Key Vault itself
data "azurerm_key_vault" "automation" {
  name                = var.key_vault_name               # CHANGE: your Key Vault name
  resource_group_name = var.key_vault_rg                  # CHANGE: resource group of Key Vault
}

# Then read the vCenter password from the vault
data "azurerm_key_vault_secret" "vcenter_pass" {
  name         = "vcenter-password"                       # CHANGE: secret name in your Key Vault
  key_vault_id = data.azurerm_key_vault.automation.id
}

# Arc Service Principal secret (used for VM onboarding)
data "azurerm_key_vault_secret" "arc_sp_secret" {
  name         = "arc-sp-secret"                          # CHANGE: secret name in your Key Vault
  key_vault_id = data.azurerm_key_vault.automation.id
}
