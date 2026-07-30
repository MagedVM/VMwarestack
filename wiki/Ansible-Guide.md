# Ansible Guide

This guide covers the Ansible configuration for managing servers across Azure and VMware.

## Directory Structure

```
ansible/
├── ansible.cfg              # Ansible configuration
├── site.yml                 # Master playbook (entry point)
├── patch_windows.yml        # Standalone Windows patching playbook
├── onboard_arc.yml          # Azure Arc onboarding playbook
├── requirements.yml         # Galaxy collection dependencies
├── inventory/
│   ├── azure.yml            # Azure dynamic inventory plugin
│   └── vmware.yml           # VMware dynamic inventory (creates windows/linux groups)
├── group_vars/
│   ├── all.yml              # Variables for all hosts
│   └── windows.yml          # WinRM connection + patching defaults for Windows
└── roles/
    ├── common/              # Base OS configuration
    ├── firewall/            # Firewall rules
    ├── monitoring/          # Azure Monitor agent
    ├── nginx_vhost/         # Nginx web server
    ├── patching/            # Linux OS patching (apt/dnf)
    ├── win_patching/        # Windows OS patching (win_updates)
    ├── vmware_snapshot/     # VMware snapshot management (rollback)
    └── arc_onboard/         # Azure Arc installation
```

## Configuration

### ansible.cfg

```ini
[defaults]
inventory = inventory/
private_key_file = ~/.ssh/ansible_id_rsa
remote_user = ansible
host_key_checking = False
forks = 10
collections_paths = ~/.ansible/collections
roles_path = roles/
stdout_callback = yaml
retry_files_enabled = False
```

### requirements.yml

```yaml
collections:
  - name: community.vmware
    version: ">=4.0.0"
  - name: azure.azcollection
    version: ">=2.0.0"
  - name: ansible.posix
  - name: community.general
  - name: ansible.windows
    version: ">=2.0.0"
  - name: community.windows
    version: ">=2.0.0"
  - name: community.crypto
```

Install with:
```bash
ansible-galaxy collection install -r requirements.yml
```

## Dynamic Inventory

### Azure Inventory (azure.yml)

```yaml
plugin: azure.azcollection.azure_rm
auth_source: env
include_vm_resource_groups:
  - "hybrid-*-rg"
keyed_groups:
  - prefix: ""
    key: tags.role | default('untagged')
hostvar_expressions:
  ansible_host: public_ipv4_addresses[0] | default(private_ipv4_addresses[0])
```

Environment variables required:
- `AZURE_SUBSCRIPTION_ID`
- `AZURE_CLIENT_ID`
- `AZURE_SECRET`
- `AZURE_TENANT`

### VMware Inventory (vmware.yml)

```yaml
plugin: community.vmware.vmware_vm_inventory
hostname: "{{ lookup('env', 'VCENTER_HOST') }}"
username: "{{ lookup('env', 'VCENTER_USER') }}"
password: "{{ lookup('env', 'VCENTER_PASS') }}"
validate_certs: false
with_tags: true
properties:
  - name
  - guest.ipAddress
  - guest.guestFamily                  # windowsGuest / linuxGuest
  - runtime.powerState
filters:
  - runtime.powerState == "poweredOn"
groups:
  windows: guest.guestFamily == "windowsGuest"
  linux: guest.guestFamily == "linuxGuest"
keyed_groups:
  - key: guest.guestFamily | default('unknown')
    prefix: os
    separator: "_"
  - key: tags.role | default('untagged')
    prefix: tag_role
    separator: "_"
  - key: tags.environment | default('untagged')
    prefix: tag_env
    separator: "_"
compose:
  ansible_host: guest.ipAddress
```

## Playbooks

### site.yml (Master Playbook)

The master playbook orchestrates all roles:

```yaml
# Play 1: Base configuration for ALL hosts
- name: Base OS configuration
  hosts: all
  become: true
  gather_facts: true
  roles:
    - role: common
      tags: [common, base]

# Play 2: Firewall for ALL hosts
- name: Configure firewalls
  hosts: all
  become: true
  roles:
    - role: firewall
      tags: [firewall, security]

# Play 3: Monitoring for ALL hosts
- name: Install monitoring
  hosts: all
  become: true
  roles:
    - role: monitoring
      tags: [monitoring, observability]

# Play 4: Web servers only
- name: Configure web servers
  hosts: tag_role_webserver:role_webserver
  become: true
  roles:
    - role: nginx_vhost
      tags: [web, nginx]

# Play 5: Linux patching (excludes Windows)
- name: Linux OS patching
  hosts: all:!windows
  become: true
  serial: "25%"
  roles:
    - role: patching
      tags: [patch, maintenance]

# Play 6: Windows patching
- name: Windows OS patching
  hosts: windows
  serial: "25%"
  pre_tasks:
    - ansible.windows.setup:
  roles:
    - role: win_patching
      tags: [winpatch, patch, maintenance]
```

### Running Playbooks

```bash
# Run everything
ansible-playbook site.yml -i inventory/

# Run specific tags
ansible-playbook site.yml -i inventory/ --tags firewall

# Run on specific hosts
ansible-playbook site.yml -i inventory/ --limit web-servers

# Dry run (check mode)
ansible-playbook site.yml -i inventory/ --check

# Verbose output
ansible-playbook site.yml -i inventory/ -vvv
```

## Roles

### common

Base OS configuration applied to all servers.

**Tasks:**
- Set timezone and configure NTP (chrony)
- Create service accounts
- Install base packages (curl, vim, htop, etc.)
- Configure SSH hardening
- Set MOTD banner

**Variables:**
```yaml
common_timezone: "Europe/Amsterdam"
common_ntp_servers:
  - 0.pool.ntp.org
  - 1.pool.ntp.org
common_packages:
  - curl
  - wget
  - vim
  - htop
  - jq
```

### firewall

Configures firewalld (RHEL) or ufw (Ubuntu).

**Tasks:**
- Install firewall package
- Enable service
- Configure default policies
- Open required ports

**Variables:**
```yaml
firewall_allowed_tcp_ports:
  - 22    # SSH
  - 80    # HTTP
  - 443   # HTTPS
firewall_allowed_services:
  - ssh
```

### monitoring

Installs Azure Monitor agent for unified observability.

**Tasks:**
- Download Azure Monitor agent
- Install agent package
- Configure workspace connection
- Enable required extensions

**Variables:**
```yaml
monitoring_workspace_id: "your-log-analytics-workspace-id"
monitoring_workspace_key: "your-workspace-key"
```

### nginx_vhost

Deploys Nginx with virtual host configuration.

**Tasks:**
- Install Nginx
- Create vhost configuration from template
- Deploy static content
- Enable site and reload

**Variables:**
```yaml
nginx_vhost_server_name: "www.example.com"
nginx_vhost_root: "/var/www/html"
nginx_vhost_index: "index.html"
```

**Templates:**
- `templates/vhost.conf.j2` - Nginx server block

### patching

Handles **Linux** OS patching with rolling updates. Automatically skips Windows hosts.

**Tasks:**
- Skip on Windows hosts (use `win_patching` instead)
- Update package cache
- Upgrade all packages (or security only)
- Check if reboot required
- Reboot if necessary (with wait)

**Variables:**
```yaml
patching_security_only: false
patching_reboot_if_required: true
patching_reboot_timeout: 600
```

**Rolling Updates:**
```yaml
serial: "25%"  # Patch 25% of hosts at a time
```

### win_patching

Handles **Windows** OS patching via Windows Update over WinRM. Targets VMs discovered from vCenter with `guest.guestFamily == "windowsGuest"`.

**Tasks:**
- Verify WinRM connectivity
- Check disk space (≥ 5 GB on C:\)
- Ensure Windows Update service is running
- Search for available updates
- Install updates with optional auto-reboot
- Second pass for chained/dependent updates

**Variables:**
```yaml
win_patching_reboot_if_required: true
win_patching_reboot_timeout: 600
win_patching_categories:
  - CriticalUpdates
  - SecurityUpdates
  - UpdateRollups
  - Updates
win_patching_reject_list: []              # KB IDs to skip
win_patching_log_path: C:\Windows\Temp\ansible_win_updates.log
```

**Standalone playbook:** `patch_windows.yml`

See the full [Windows Patching Guide](Windows-Patching-Guide.md) for prerequisites, WinRM setup, and usage examples.

### arc_onboard

Installs Azure Arc agent on non-Azure VMs.

**Tasks:**
- Download Arc agent installer
- Install agent (idempotent)
- Check connection status
- Connect to Azure Arc (if not connected)
- Clean up installer

**Variables:**
```yaml
arc_agent_url: "https://aka.ms/azcmagent-linux"
arc_resource_group: "rg-arc-machines"
arc_location: "westeurope"
arc_tenant_id: "{{ lookup('env', 'ARC_TENANT_ID') }}"
arc_subscription_id: "{{ lookup('env', 'ARC_SUBSCRIPTION_ID') }}"
arc_sp_id: "{{ lookup('env', 'ARC_SP_ID') }}"
arc_sp_secret: "{{ lookup('env', 'ARC_SP_SECRET') }}"
```

## Group Variables

### group_vars/all.yml

Variables applied to all hosts:

```yaml
# Timezone
timezone: "UTC"

# Service account
ansible_service_user: ansible

# Base packages installed on every server
common_packages:
  - curl
  - wget
  - vim
  - htop
  - jq
  - python3
  - open-vm-tools

# NTP
ntp_servers:
  - 0.pool.ntp.org
  - 1.pool.ntp.org

# Azure Arc
arc_resource_group: "rg-arc-machines"
arc_location: "westeurope"
```

## Tags Reference

| Tag | Roles | Purpose |
|-----|-------|---------|
| `common`, `base` | common | Base OS setup |
| `firewall`, `security` | firewall | Firewall configuration |
| `monitoring`, `observability` | monitoring | Azure Monitor |
| `web`, `nginx` | nginx_vhost | Web server |
| `patch`, `maintenance` | patching, win_patching | OS updates (Linux + Windows) |
| `winpatch` | win_patching | Windows patching only |
| `snapshot`, `pre-patch` | vmware_snapshot | VMware snapshot create |
| `validate`, `post-patch` | *(inline tasks)* | Post-patch health check |
| `wave1` | win_patching | Dev/Test Windows VMs |
| `wave2` | win_patching | Production Windows VMs |
| `wave3` | win_patching | Untagged Windows VMs |
| `arc` | arc_onboard | Azure Arc |

## Best Practices

1. **Use tags** - Enable selective execution
2. **Idempotent tasks** - Safe to run multiple times
3. **Use `no_log: true`** - Protect sensitive data in output
4. **Rolling updates** - Use `serial` for patching
5. **Check mode** - Test with `--check` first
6. **Fact caching** - Speed up repeated runs

## Next Steps

- [Windows Patching Guide](Windows-Patching-Guide.md) - vCenter Windows VM discovery, snapshots, and patching pipeline
- [Azure Arc Integration](Azure-Arc-Integration.md) - Detailed Arc setup
- [Pipeline Reference](Pipeline-Reference.md) - Automated execution
- [Troubleshooting](Troubleshooting.md) - Common issues
