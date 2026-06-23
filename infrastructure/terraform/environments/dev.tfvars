# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  dev.tfvars — Development environment values                                ║
# ║  Usage: terraform apply -var-file=environments/dev.tfvars                   ║
# ║  Small VMs, low counts, cheaper resources.                                  ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

environment = "dev"                          # Environment tag

# ─── VMware ──────────────────────────────────────────────────
vsphere_cluster        = "Dev-Cluster"       # CHANGE: your dev cluster name
vsphere_vm_count       = 1                   # Just 1 VM for dev
vsphere_vm_cpu         = 2                   # Small CPU allocation
vsphere_vm_memory_mb   = 2048                # 2 GB RAM — enough for testing
vsphere_vm_name_prefix = "dev-vm"            # Naming: dev-vm-01

# ─── Azure ───────────────────────────────────────────────────
azure_vm_count = 1                           # Just 1 Azure VM for dev
azure_vm_size  = "Standard_B2s"              # Burstable — cheapest for dev/test
