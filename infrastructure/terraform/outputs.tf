# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  outputs.tf — Values exported for Ansible and pipeline consumption          ║
# ║  The pipeline runs: terraform output -json > tf_outputs.json                ║
# ║  Then Ansible reads the JSON to know which VMs were created.                ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── VMWARE OUTPUTS ──────────────────────────────────────────────────────────

output "vmware_vm_ips" {
  description = "IP addresses of all VMware VMs created"
  value       = module.vsphere_vm.vm_ips       # List of IPs from the module
  # Example: ["192.168.10.50", "192.168.10.51"]
  # The pipeline parses this to build an Ansible inventory on the fly.
}

output "vmware_vm_names" {
  description = "Names of all VMware VMs created"
  value       = module.vsphere_vm.vm_names     # List of VM names
  # Example: ["hybrid-prod-vm-01", "hybrid-prod-vm-02"]
}

# ─── AZURE OUTPUTS ───────────────────────────────────────────────────────────

output "azure_vm_private_ips" {
  description = "Private IPs of all Azure VMs"
  value       = module.azure_vm.private_ips
  # Example: ["10.0.1.4", "10.0.1.5"]
}

output "azure_vm_names" {
  description = "Names of all Azure VMs"
  value       = module.azure_vm.vm_names
}

output "resource_group_name" {
  description = "Name of the Azure resource group"
  value       = azurerm_resource_group.main.name
  # Useful for Ansible Azure dynamic inventory filtering
}

output "vnet_id" {
  description = "Azure VNet resource ID"
  value       = module.azure_network.vnet_id
}

output "web_subnet_id" {
  description = "Web-tier subnet resource ID"
  value       = module.azure_network.web_subnet_id
}

# ─── ENVIRONMENT INFO ────────────────────────────────────────────────────────

output "environment" {
  description = "Which environment was deployed"
  value       = var.environment
}

output "deployment_timestamp" {
  description = "When this deployment ran"
  value       = timestamp()
}
