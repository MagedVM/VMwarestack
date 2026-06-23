# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║  modules/vsphere-vm/main.tf — Reusable VMware VM provisioning module        ║
# ║  Creates N VMs from a template with static IPs and guest customization.     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ─── VARIABLES ────────────────────────────────────────────────────────────────

variable "vm_count"    { type = number }           # How many VMs to create
variable "datacenter"  { type = string }           # vSphere datacenter name
variable "cluster"     { type = string }           # vSphere cluster name
variable "datastore"   { type = string }           # Datastore for VM disks
variable "network"     { type = string }           # Port group / network name
variable "template"    { type = string }           # VM template to clone
variable "folder"      { type = string }           # vSphere folder path
variable "name_prefix" { type = string }           # VM name prefix
variable "num_cpus"    { type = number }           # CPUs per VM
variable "memory_mb"   { type = number }           # RAM in MB per VM
variable "ip_base"     { type = string }           # Starting IP (last octet incremented)
variable "gateway"     { type = string }           # Default gateway
variable "netmask"     { type = number }           # CIDR mask (e.g. 24)
variable "dns_servers" { type = list(string) }     # DNS servers
variable "domain"      { type = string }           # DNS domain

# ─── DATA SOURCES ────────────────────────────────────────────────────────────
# These READ existing vSphere objects — they don't create anything.
# Terraform uses their IDs to place the new VMs correctly.

# The datacenter is the top-level container in vSphere.
# Every other data source needs datacenter_id to scope its lookup.
data "vsphere_datacenter" "dc" {
  name = var.datacenter                            # CHANGE: matches your vCenter datacenter
}

# The datastore is where VM disk files (.vmdk) are stored.
# Can be local SSD, SAN, NFS, or vSAN.
data "vsphere_datastore" "ds" {
  name          = var.datastore                    # CHANGE: matches your datastore name
  datacenter_id = data.vsphere_datacenter.dc.id   # Scoped to this datacenter
}

# The compute cluster determines which ESXi hosts can run the VM.
# DRS (if enabled) will automatically balance VMs across hosts.
data "vsphere_compute_cluster" "cl" {
  name          = var.cluster                      # CHANGE: matches your cluster name
  datacenter_id = data.vsphere_datacenter.dc.id
}

# The network determines which VLAN/port group the VM's NIC connects to.
data "vsphere_network" "net" {
  name          = var.network                      # CHANGE: matches your port group name
  datacenter_id = data.vsphere_datacenter.dc.id
}

# The template is an existing VM that gets cloned.
# We read its properties to ensure the clone matches exactly.
data "vsphere_virtual_machine" "tpl" {
  name          = var.template                     # CHANGE: matches your template name
  datacenter_id = data.vsphere_datacenter.dc.id
}

# ─── LOCAL COMPUTED VALUES ───────────────────────────────────────────────────

locals {
  # Split the base IP into parts so we can increment the last octet.
  # Example: "192.168.10.50" → ["192","168","10","50"]
  ip_parts = split(".", var.ip_base)

  # Base value of the last octet (50 in the example above).
  ip_last_octet = tonumber(local.ip_parts[3])

  # First three octets stay the same for all VMs.
  ip_prefix = "${local.ip_parts[0]}.${local.ip_parts[1]}.${local.ip_parts[2]}"
}

# ─── VM RESOURCE ─────────────────────────────────────────────────────────────
# This is the actual VM creation. count = var.vm_count creates N VMs.
# count.index goes from 0 to (vm_count - 1).

resource "vsphere_virtual_machine" "vm" {
  count = var.vm_count                             # Create this many VMs

  # ── Name & Placement ──────────────────────────────────────
  # format() with %02d gives zero-padded numbers: 01, 02, 03...
  name             = format("${var.name_prefix}-%02d", count.index + 1)
  resource_pool_id = data.vsphere_compute_cluster.cl.resource_pool_id  # From cluster
  datastore_id     = data.vsphere_datastore.ds.id                      # Where to store disk
  folder           = var.folder                                         # vSphere folder

  # ── Hardware ───────────────────────────────────────────────
  num_cpus = var.num_cpus                          # vCPU count
  memory   = var.memory_mb                         # RAM in MB

  # guest_id tells VMware what OS is running inside.
  # Must match the template's OS type (e.g. "ubuntu64Guest", "rhel8_64Guest").
  # If wrong, VMware Tools and guest customization may break.
  guest_id = data.vsphere_virtual_machine.tpl.guest_id

  # ── Network ────────────────────────────────────────────────
  network_interface {
    network_id   = data.vsphere_network.net.id     # Which port group to connect
    # adapter_type must match the template's NIC type (usually vmxnet3).
    # vmxnet3 is the modern paravirtual adapter — much faster than e1000.
    adapter_type = data.vsphere_virtual_machine.tpl.network_interface_types[0]
  }

  # ── Disk ───────────────────────────────────────────────────
  disk {
    label            = "disk0"                      # vSphere display label
    # Inherit size from template — ensures clone matches template exactly.
    # If you need a bigger disk, set size > template size here.
    size             = data.vsphere_virtual_machine.tpl.disks[0].size
    # thin_provisioned = true means the .vmdk only uses space as data is written.
    # false = thick provisioned — full disk size allocated immediately on datastore.
    thin_provisioned = data.vsphere_virtual_machine.tpl.disks[0].thin_provisioned
  }

  # ── Clone from Template ────────────────────────────────────
  clone {
    # template_uuid identifies WHICH template to clone.
    # This is the MoRef UUID that Terraform read from the data source.
    template_uuid = data.vsphere_virtual_machine.tpl.id

    # customize runs VMware guest customization AFTER cloning.
    # It uses VMware Tools (must be installed in the template!) to:
    # - Set hostname
    # - Configure network (IP, gateway, DNS)
    # - Join domain (optional)
    customize {
      linux_options {
        host_name = format("${var.name_prefix}-%02d", count.index + 1)
        domain    = var.domain                     # DNS domain suffix
      }

      network_interface {
        # Calculate IP: base + count.index
        # Example: base=50, index=0 → .50, index=1 → .51
        ipv4_address = "${local.ip_prefix}.${local.ip_last_octet + count.index}"
        ipv4_netmask = var.netmask                 # Usually 24
      }

      ipv4_gateway    = var.gateway                # Default route
      dns_server_list = var.dns_servers            # DNS resolution
    }
  }

  # ── Lifecycle ──────────────────────────────────────────────
  lifecycle {
    # Ignore changes to annotation — vCenter may update it outside Terraform.
    # Without this, Terraform would show "drift" on every plan.
    ignore_changes = [annotation]
  }
}

# ─── OUTPUTS ─────────────────────────────────────────────────────────────────

output "vm_ips" {
  description = "IP addresses of created VMs"
  value       = vsphere_virtual_machine.vm[*].default_ip_address
  # The [*] syntax collects the attribute from ALL instances into a list.
  # Example: ["192.168.10.50", "192.168.10.51"]
}

output "vm_names" {
  description = "Names of created VMs"
  value       = vsphere_virtual_machine.vm[*].name
}

output "vm_ids" {
  description = "vSphere MoRef IDs of created VMs"
  value       = vsphere_virtual_machine.vm[*].id
}
