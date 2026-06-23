# Hybrid Cloud Automation

Infrastructure-as-Code (IaC) for managing hybrid environments spanning **VMware vSphere** (on-premises) and **Microsoft Azure** (cloud), unified through **Azure Arc**.

## Overview

This repository automates the complete lifecycle of hybrid infrastructure:

| Phase | Tool | Purpose |
|-------|------|---------|
| **Day 0** | Terraform | Provision VMs, networks, storage on both Azure and VMware |
| **Day 1** | Ansible | Configure OS, install applications, harden security |
| **Day 2** | Ansible | Patch management, drift remediation, compliance |
| **Bridge** | Azure Arc | Project on-prem VMs into Azure for unified management |
| **CI/CD** | Azure DevOps | Automated pipelines with approval gates |

## Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           Azure DevOps Pipeline                              │
│  ┌─────────┐   ┌─────────┐   ┌─────────┐   ┌─────────┐   ┌─────────────┐   │
│  │Validate │ → │  Plan   │ → │  Apply  │ → │Arc Onbd │ → │  Configure  │   │
│  └─────────┘   └─────────┘   └─────────┘   └─────────┘   └─────────────┘   │
└────────────────────────────────┬────────────────────────────────────────────┘
                                 │
          ┌──────────────────────┴──────────────────────┐
          ▼                                             ▼
┌─────────────────────────┐               ┌─────────────────────────┐
│     Microsoft Azure     │               │   On-Premises VMware    │
│  ┌───────────────────┐  │               │  ┌───────────────────┐  │
│  │  Resource Group   │  │               │  │    vCenter 7/8    │  │
│  │  ┌─────────────┐  │  │               │  │  ┌─────────────┐  │  │
│  │  │   VNet      │  │  │               │  │  │  Datacenter │  │  │
│  │  │  ┌───────┐  │  │  │               │  │  │  ┌───────┐  │  │  │
│  │  │  │ VMs   │  │  │  │   Azure Arc   │  │  │  │ VMs   │  │  │  │
│  │  │  └───────┘  │  │  │◄─────────────►│  │  │  └───────┘  │  │  │
│  │  └─────────────┘  │  │               │  │  └─────────────┘  │  │
│  └───────────────────┘  │               │  └───────────────────┘  │
└─────────────────────────┘               └─────────────────────────┘
```

## Repository Structure

```
hybrid-automation-repo/
├── README.md                        # This file
├── infrastructure/
│   ├── azure-pipelines.yml          # CI/CD pipeline definition
│   ├── terraform/
│   │   ├── main.tf                  # Root module - orchestrates all resources
│   │   ├── variables.tf             # Input variable declarations
│   │   ├── outputs.tf               # Output values for downstream tools
│   │   ├── providers.tf             # Provider configurations
│   │   ├── versions.tf              # Version constraints
│   │   ├── modules/
│   │   │   ├── azure-network/       # VNet, subnets, NSGs
│   │   │   ├── azure-vm/            # Azure Linux VMs
│   │   │   └── vsphere-vm/          # VMware VMs from template
│   │   └── environments/
│   │       ├── dev.tfvars           # Development environment values
│   │       └── prod.tfvars          # Production environment values
│   ├── ansible/
│   │   ├── ansible.cfg              # Ansible configuration
│   │   ├── site.yml                 # Master playbook
│   │   ├── onboard_arc.yml          # Azure Arc onboarding playbook
│   │   ├── requirements.yml         # Galaxy collection dependencies
│   │   ├── inventory/
│   │   │   ├── azure.yml            # Azure dynamic inventory
│   │   │   └── vmware.yml           # VMware dynamic inventory
│   │   ├── group_vars/
│   │   │   └── all.yml              # Variables for all hosts
│   │   └── roles/
│   │       ├── common/              # Base OS configuration
│   │       ├── firewall/            # firewalld/ufw configuration
│   │       ├── monitoring/          # Azure Monitor agent
│   │       ├── nginx_vhost/         # Nginx web server setup
│   │       ├── patching/            # OS patching (apt/dnf)
│   │       └── arc_onboard/         # Azure Arc agent installation
│   └── docs/
│       └── runbooks/
│           └── bootstrap.md         # One-time setup guide
└── wiki/                            # Detailed documentation
    ├── Home.md
    ├── Getting-Started.md
    ├── Terraform-Guide.md
    ├── Ansible-Guide.md
    ├── Azure-Arc-Integration.md
    ├── Pipeline-Reference.md
    └── Troubleshooting.md
```

## Prerequisites

1. **Azure subscription** with Contributor access
2. **VMware vCenter** 7.x or 8.x with a service account
3. **Azure DevOps** organization and project
4. **Self-hosted agent** that can reach both vCenter (on-prem) and Azure (internet)
5. **SSH key pair** for Ansible to connect to managed VMs

## Quick Start

### 1. Bootstrap Azure Resources (one-time)

```bash
# See docs/runbooks/bootstrap.md for complete instructions
az group create --name rg-automation --location westeurope
az keyvault create --name kv-automation-prod --resource-group rg-automation
```

### 2. Install Dependencies

```bash
pip install ansible-core pyVmomi azure-mgmt-resource
ansible-galaxy collection install -r infrastructure/ansible/requirements.yml
```

### 3. Initialize and Apply Terraform

```bash
cd infrastructure/terraform
terraform init
terraform plan -var-file=environments/dev.tfvars
terraform apply -var-file=environments/dev.tfvars
```

### 4. Configure with Ansible

```bash
cd infrastructure/ansible
ansible-playbook site.yml -i inventory/
```

## Configuration

### Required Changes

Search for `# CHANGE:` comments throughout the codebase. Every line requiring environment-specific values is marked.

Key files to customize:
- `terraform/variables.tf` - Default values for all variables
- `terraform/environments/*.tfvars` - Per-environment overrides
- `ansible/group_vars/all.yml` - Ansible variables
- `azure-pipelines.yml` - Pipeline configuration

### Secrets Management

All secrets are stored in Azure Key Vault and accessed via:
- **Terraform**: `azurerm_key_vault_secret` data source
- **Ansible**: Environment variables from pipeline
- **Pipeline**: Variable group linked to Key Vault

**Never commit credentials to this repository.**

## Pipeline Stages

| Stage | Trigger | Description |
|-------|---------|-------------|
| **Validate** | PR + Push | Terraform validate/fmt, Ansible lint |
| **Plan** | PR + Push | Terraform plan (dry run) |
| **Apply** | Push to main | Terraform apply (requires approval for prod) |
| **Arc Onboard** | After Apply | Install Azure Arc agent on VMware VMs |
| **Configure** | After Arc | Run Ansible site.yml on all hosts |

## Ansible Roles

| Role | Purpose | Tags |
|------|---------|------|
| `common` | Base OS hardening, NTP, packages | `common`, `base` |
| `firewall` | Configure firewalld/ufw rules | `firewall`, `security` |
| `monitoring` | Install Azure Monitor agent | `monitoring`, `observability` |
| `nginx_vhost` | Deploy Nginx with virtual hosts | `web`, `nginx` |
| `patching` | OS patching (rolling 25%) | `patch`, `maintenance` |
| `arc_onboard` | Azure Arc agent installation | `arc` |

Run specific roles:
```bash
ansible-playbook site.yml -i inventory/ --tags firewall
ansible-playbook site.yml -i inventory/ --tags patch
```

## Documentation

See the [wiki/](wiki/) directory for detailed documentation:
- [Getting Started](wiki/Getting-Started.md)
- [Terraform Guide](wiki/Terraform-Guide.md)
- [Ansible Guide](wiki/Ansible-Guide.md)
- [Azure Arc Integration](wiki/Azure-Arc-Integration.md)
- [Pipeline Reference](wiki/Pipeline-Reference.md)
- [Troubleshooting](wiki/Troubleshooting.md)

## Contributing

1. Create a feature branch from `main`
2. Make changes and test locally
3. Open a Pull Request - pipeline runs Validate + Plan automatically
4. Review the Terraform plan output
5. Merge to main - Apply stage deploys changes

## License

Internal use only. Contact the infrastructure team for access.
