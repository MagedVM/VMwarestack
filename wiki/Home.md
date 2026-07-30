# Hybrid Cloud Automation Wiki

Welcome to the documentation for the Hybrid Cloud Automation repository. This wiki provides comprehensive guides for deploying and managing infrastructure across VMware vSphere and Microsoft Azure.

## Quick Navigation

| Guide | Description |
|-------|-------------|
| [Getting Started](Getting-Started.md) | Prerequisites, initial setup, first deployment |
| [Terraform Guide](Terraform-Guide.md) | Infrastructure provisioning reference |
| [Ansible Guide](Ansible-Guide.md) | Configuration management and roles |
| [Azure Arc Integration](Azure-Arc-Integration.md) | Connecting on-prem VMs to Azure |
| [Windows Patching Guide](Windows-Patching-Guide.md) | vCenter Windows VM discovery and OS patching |
| [Pipeline Reference](Pipeline-Reference.md) | CI/CD pipeline stages and configuration |
| [Troubleshooting](Troubleshooting.md) | Common issues and solutions |

## Architecture Overview

This repository implements a hybrid cloud architecture:

```
┌────────────────────────────────────────────────────────────────┐
│                    Control Plane (Azure)                        │
│  ┌──────────────┐  ┌──────────────┐  ┌──────────────────────┐  │
│  │ Azure DevOps │  │  Key Vault   │  │ Azure Resource Mgr   │  │
│  │  Pipelines   │  │   Secrets    │  │  + Azure Arc         │  │
│  └──────────────┘  └──────────────┘  └──────────────────────┘  │
└────────────────────────────────────────────────────────────────┘
                              │
         ┌────────────────────┴────────────────────┐
         ▼                                         ▼
┌─────────────────────┐                 ┌─────────────────────┐
│   Azure Cloud       │                 │  On-Premises        │
│  ┌───────────────┐  │                 │  ┌───────────────┐  │
│  │ Terraform     │  │                 │  │ Terraform     │  │
│  │ azure-vm      │  │                 │  │ vsphere-vm    │  │
│  │ azure-network │  │                 │  │ module        │  │
│  └───────────────┘  │                 │  └───────────────┘  │
│         │           │                 │         │           │
│  ┌───────────────┐  │                 │  ┌───────────────┐  │
│  │ Ansible roles │  │                 │  │ Ansible roles │  │
│  │ (all hosts)   │  │                 │  │ + Arc agent   │  │
│  └───────────────┘  │                 │  └───────────────┘  │
└─────────────────────┘                 └─────────────────────┘
```

## Key Concepts

### Day 0/1/2 Operations

- **Day 0 (Terraform)**: Initial infrastructure provisioning - VMs, networks, storage
- **Day 1 (Ansible)**: Post-provisioning configuration - OS setup, applications, security
- **Day 2 (Ansible)**: Ongoing operations - patching, drift remediation, compliance

### Infrastructure as Code

All infrastructure is defined declaratively:
- Terraform manages the "what" - desired state of infrastructure
- Ansible manages the "how" - configuration and compliance
- Git provides version control and audit trail
- Pipelines ensure consistent, automated deployment

### Hybrid Management with Azure Arc

Azure Arc extends Azure management to on-premises VMware VMs:
- Unified inventory across cloud and on-prem
- Azure Policy for compliance
- Azure Monitor for observability
- Azure Defender for security

## Support

For issues or questions:
1. Check the [Troubleshooting](Troubleshooting.md) guide
2. Review the runbooks in `docs/runbooks/`
3. Contact the infrastructure team
