# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  prod.tfvars — Production environment values                                ║
# ║  Usage: terraform apply -var-file=environments/prod.tfvars                  ║
# ║  Larger VMs, higher counts, premium resources.                              ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

environment = "prod"

# ─── VMware ──────────────────────────────────────────────────
vsphere_cluster        = "Prod-Cluster"      # CHANGE: your production cluster name
vsphere_vm_count       = 3                   # 3 VMs for HA / load balancing
vsphere_vm_cpu         = 4                   # More CPU for production workloads
vsphere_vm_memory_mb   = 8192                # 8 GB RAM
vsphere_vm_name_prefix = "prod-vm"

# ─── Azure ───────────────────────────────────────────────────
azure_vm_count = 3                           # 3 Azure VMs for production
azure_vm_size  = "Standard_D4s_v3"           # 4 vCPUs, 16 GB RAM — production-grade
