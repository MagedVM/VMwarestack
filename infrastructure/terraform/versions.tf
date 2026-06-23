# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  versions.tf — Provider versions + Remote state backend                     ║
# ║  This file is read FIRST by terraform init.                                 ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

terraform {
  # Minimum Terraform CLI version required to run this code.
  # Anyone running this must have >= 1.6.0 installed.
  required_version = ">= 1.6.0"     # CHANGE: match your installed version

  # ─── REQUIRED PROVIDERS ──────────────────────────────────────
  # Terraform downloads these plugins on `terraform init`.
  # The "~>" operator means "compatible with" (allows patch updates).
  required_providers {

    # VMware vSphere provider — talks to vCenter API
    # Docs: https://registry.terraform.io/providers/hashicorp/vsphere
    vsphere = {
      source  = "hashicorp/vsphere"
      version = "~> 2.6"            # Allows 2.6.x but not 3.0
    }

    # Azure Resource Manager provider — talks to Azure APIs
    # Docs: https://registry.terraform.io/providers/hashicorp/azurerm
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 3.90"           # Allows 3.90.x but not 4.0
    }

    # Azure Active Directory provider — for service principals, groups
    # Needed if you create SPs or manage AD objects via Terraform
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 2.47"
    }
  }

  # ─── REMOTE STATE BACKEND ─────────────────────────────────────
  # Stores terraform.tfstate in Azure Blob Storage instead of locally.
  # WHY: state file contains all resource IDs, some secrets, and must
  # be shared between team members and CI/CD pipelines.
  # The storage account must be created BEFORE running terraform init
  # (see docs/runbooks/bootstrap.md).
  backend "azurerm" {
    resource_group_name  = "rg-automation"              # CHANGE: your bootstrap resource group
    storage_account_name = "stterraformstate"            # CHANGE: your storage account name
    container_name       = "tfstate"                     # CHANGE: your blob container name
    key                  = "hybrid/terraform.tfstate"    # Path inside the container (per workspace)
    # State locking is automatic with Azure Blob leases —
    # prevents two people from running terraform apply simultaneously.
  }
}
