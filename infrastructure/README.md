# Hybrid Cloud Automation — VMware + Azure + Azure Arc

## Overview
This repository contains the full Infrastructure-as-Code (IaC) automation for a hybrid
environment spanning on-premises VMware vSphere and Microsoft Azure, unified with Azure Arc.

## Tech Stack
| Tool           | Purpose                                              |
|----------------|------------------------------------------------------|
| Terraform      | Day 0 — provision VMs, networks, storage             |
| Ansible        | Day 1/2 — configure OS, apps, patching, drift fix    |
| Azure Arc      | Bridge — project VMware VMs into Azure management    |
| Azure DevOps   | CI/CD — pipelines with approval gates                |
| Azure Key Vault| Secrets — no credentials in code, ever               |

## Prerequisites (before you start)
1. Azure subscription with Contributor access
2. VMware vCenter 7.x or 8.x with a service account
3. Azure DevOps organization + project
4. A self-hosted Linux agent that can reach BOTH vCenter and Azure
5. SSH key pair for Ansible → VM communication

## Quick Start
```bash
# 1. Bootstrap Azure resources (one-time, see docs/runbooks/bootstrap.md)
# 2. Install tools on your agent/workstation:
pip install ansible-core pyVmomi azure-mgmt-resource
ansible-galaxy collection install -r ansible/requirements.yml
# 3. Initialize Terraform:
cd terraform && terraform init
# 4. Plan + Apply:
terraform plan -var-file=environments/dev.tfvars
terraform apply -var-file=environments/dev.tfvars
# 5. Configure with Ansible:
cd ../ansible && ansible-playbook site.yml -i inventory/
```

## Repository Structure
```
infrastructure/
├── azure-pipelines.yml          # CI/CD pipeline definition
├── terraform/                   # All infrastructure provisioning
│   ├── modules/                 # Reusable Terraform modules
│   └── environments/            # Per-environment variable files
├── ansible/                     # All configuration management
│   ├── roles/                   # Ansible roles library
│   ├── inventory/               # Dynamic inventory plugins
│   └── group_vars/              # Environment-specific variables
└── docs/                        # Runbooks and architecture docs
```

## ⚠️  WHAT YOU MUST CHANGE
Search for `# CHANGE:` in any file — every line that needs your environment's
specific values is marked with this tag. Do NOT commit real credentials.
