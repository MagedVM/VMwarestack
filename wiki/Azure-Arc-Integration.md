# Azure Arc Integration

Azure Arc extends Azure management capabilities to on-premises VMware VMs, providing a unified control plane across hybrid infrastructure.

## Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                        Azure Portal                              │
│  ┌────────────────────────────────────────────────────────────┐ │
│  │                    Azure Arc                                │ │
│  │  ┌─────────────┐  ┌─────────────┐  ┌─────────────────────┐ │ │
│  │  │  Inventory  │  │   Policy    │  │      Monitor        │ │ │
│  │  │  (all VMs)  │  │ Compliance  │  │    (all metrics)    │ │ │
│  │  └─────────────┘  └─────────────┘  └─────────────────────┘ │ │
│  └────────────────────────────────────────────────────────────┘ │
└─────────────────────────────────────────────────────────────────┘
                              ▲
                              │ Azure Arc Agent
          ┌───────────────────┴───────────────────┐
          │                                       │
┌─────────────────────┐             ┌─────────────────────┐
│   Azure VMs         │             │   VMware VMs        │
│   (native)          │             │   (Arc-enabled)     │
│                     │             │                     │
│  Already in Azure   │             │  azcmagent →Azure   │
└─────────────────────┘             └─────────────────────┘
```

## Benefits

| Capability | Description |
|------------|-------------|
| **Unified Inventory** | See all VMs (Azure + VMware) in one place |
| **Azure Policy** | Apply governance policies across all machines |
| **Azure Monitor** | Centralized metrics, logs, and alerts |
| **Azure Defender** | Security posture management |
| **Azure Update Management** | Unified patching |
| **Azure Automation** | Run scripts on any machine |
| **RBAC** | Consistent access control |

## Prerequisites

### Azure Requirements

1. **Resource Group** for Arc machine objects
   ```bash
   az group create --name rg-arc-machines --location westeurope
   ```

2. **Service Principal** for Arc onboarding
   ```bash
   az ad sp create-for-rbac \
     --name sp-arc-onboarding \
     --role "Azure Connected Machine Onboarding" \
     --scopes /subscriptions/<subscription-id>/resourceGroups/rg-arc-machines
   ```

3. **Required Resource Providers**
   ```bash
   az provider register --namespace Microsoft.HybridCompute
   az provider register --namespace Microsoft.GuestConfiguration
   ```

### VM Requirements

- Linux: Ubuntu 18.04+, RHEL 7+, SLES 12+, or Debian 9+
- Network access to Azure endpoints (HTTPS 443)
- Python 3.x installed
- SSH access for Ansible

### Network Requirements

The Arc agent needs outbound HTTPS access to:
- `management.azure.com`
- `login.microsoftonline.com`
- `*.his.arc.azure.com`
- `*.guestconfiguration.azure.com`
- `guestnotificationservice.azure.com`

## Onboarding Methods

### Method 1: Ansible Role (Recommended)

The `arc_onboard` role provides idempotent onboarding:

```bash
# Run Arc onboarding playbook
ansible-playbook onboard_arc.yml \
  -i inventory/vmware.yml \
  --private-key ~/.ssh/ansible_id_rsa \
  -e "arc_resource_group=rg-arc-machines" \
  -e "arc_location=westeurope"
```

**How it works:**

1. Downloads Arc agent installer
2. Installs agent (skips if already installed)
3. Checks if already connected
4. Connects to Azure Arc (if not connected)
5. Cleans up installer script

### Method 2: Terraform null_resource

Uncomment in `main.tf` for Terraform-based onboarding:

```hcl
resource "null_resource" "arc_onboard" {
  count      = var.vsphere_vm_count
  depends_on = [module.vsphere_vm]

  connection {
    type        = "ssh"
    host        = module.vsphere_vm.vm_ips[count.index]
    user        = "ansible"
    private_key = file("~/.ssh/ansible_id_rsa")
  }

  provisioner "remote-exec" {
    inline = [
      "curl -sL https://aka.ms/azcmagent-linux | sudo bash",
      "sudo azcmagent connect ...",
    ]
  }
}
```

### Method 3: Manual/Script

For ad-hoc onboarding:

```bash
# On the target VM
curl -sL https://aka.ms/azcmagent-linux | sudo bash

sudo azcmagent connect \
  --resource-group "rg-arc-machines" \
  --tenant-id "<tenant-id>" \
  --location "westeurope" \
  --subscription-id "<subscription-id>" \
  --service-principal-id "<sp-client-id>" \
  --service-principal-secret "<sp-secret>"
```

## Pipeline Integration

The `ArcOnboard` stage in azure-pipelines.yml:

```yaml
- stage: ArcOnboard
  displayName: "4 — Azure Arc onboarding"
  dependsOn: Apply
  jobs:
    - job: OnboardToArc
      steps:
        - download: current
          artifact: tf_outputs

        - script: |
            VMWARE_IPS=$(jq -r '.vmware_vm_ips.value // [] | join(",")' \
              $(Pipeline.Workspace)/tf_outputs/tf_outputs.json)

            if [ -n "$VMWARE_IPS" ]; then
              ansible-playbook onboard_arc.yml \
                -i "$VMWARE_IPS," \
                --private-key ~/.ssh/ansible_id_rsa \
                -e "arc_resource_group=rg-arc-machines" \
                -e "arc_location=westeurope"
            fi
          env:
            ARC_SP_ID: $(arc-sp-id)
            ARC_SP_SECRET: $(arc-sp-secret)
            ARC_TENANT_ID: $(arm-tenant-id)
            ARC_SUBSCRIPTION_ID: $(arm-subscription-id)
```

## Verification

### Check Agent Status

```bash
# On the VM
sudo azcmagent show

# Expected output:
# Resource Name: vm-prod-01
# Resource Group: rg-arc-machines
# Status: Connected
```

### In Azure Portal

1. Navigate to **Azure Arc** → **Machines**
2. Verify VMs appear with "Connected" status
3. Check resource group and tags

### Using Azure CLI

```bash
az connectedmachine list \
  --resource-group rg-arc-machines \
  --output table
```

## Post-Onboarding

### Enable Azure Monitor

```bash
az connectedmachine extension create \
  --machine-name vm-prod-01 \
  --resource-group rg-arc-machines \
  --name AzureMonitorLinuxAgent \
  --publisher Microsoft.Azure.Monitor \
  --type AzureMonitorLinuxAgent
```

### Apply Azure Policy

Assign policies at the resource group level:
- "Configure Linux Arc machines to run Azure Monitor Agent"
- "Audit Linux machines that have accounts without passwords"
- "Configure secure communication protocols"

### Enable Update Management

```bash
az connectedmachine extension create \
  --machine-name vm-prod-01 \
  --resource-group rg-arc-machines \
  --name MDE.Linux \
  --publisher Microsoft.Azure.AzureDefenderForServers \
  --type MDE.Linux
```

## Troubleshooting

### Agent Not Connecting

```bash
# Check agent logs
sudo journalctl -u azcmagent -f

# Test network connectivity
curl -v https://management.azure.com

# Check proxy settings
cat /etc/environment | grep -i proxy
```

### Service Principal Issues

```bash
# Verify SP has correct role
az role assignment list --assignee <sp-id> --output table

# Test SP authentication
az login --service-principal \
  --username <sp-id> \
  --password <sp-secret> \
  --tenant <tenant-id>
```

### Re-onboarding

```bash
# Disconnect and reconnect
sudo azcmagent disconnect
sudo azcmagent connect --resource-group ... --tenant-id ...
```

## Security Considerations

1. **Service Principal Scope** - Limit to specific resource group
2. **Secret Rotation** - Rotate SP credentials periodically
3. **Network Security** - Use private endpoints if possible
4. **RBAC** - Use least-privilege roles for Arc operations
5. **Audit Logging** - Enable diagnostic settings on Arc resource group

## Next Steps

- [Pipeline Reference](Pipeline-Reference.md) - Full CI/CD workflow
- [Troubleshooting](Troubleshooting.md) - Common issues
