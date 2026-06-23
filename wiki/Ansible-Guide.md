# Ansible Guide

This guide covers the Ansible configuration for managing servers across Azure and VMware.

## Directory Structure

```
ansible/
├── ansible.cfg              # Ansible configuration
├── site.yml                 # Master playbook (entry point)
├── onboard_arc.yml          # Azure Arc onboarding playbook
├── requirements.yml         # Galaxy collection dependencies
├── inventory/
│   ├── azure.yml            # Azure dynamic inventory plugin
│   └── vmware.yml           # VMware dynamic inventory plugin
├── group_vars/
│   └── all.yml              # Variables for all hosts
└── roles/
    ├── common/              # Base OS configuration
    ├── firewall/            # Firewall rules
    ├── monitoring/          # Azure Monitor agent
    ├── nginx_vhost/         # Nginx web server
    ├── patching/            # OS patching
    └── arc_onboard/         # Azure Arc installation
```

## Configuration

### ansible.cfg

```ini
[defaults]
inventory = inventory/
roles_path = roles/
host_key_checking = False
retry_files_enabled = False
gathering = smart
fact_caching = jsonfile
fact_caching_connection = /tmp/ansible_facts

[privilege_escalation]
become = True
become_method = sudo
become_user = root

[ssh_connection]
pipelining = True
ssh_args = -o ControlMaster=auto -o ControlPersist=60s
```

### requirements.yml

```yaml
collections:
  - name: community.vmware
    version: ">=3.0.0"
  - name: azure.azcollection
    version: ">=1.15.0"
  - name: community.general
    version: ">=6.0.0"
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
strict: false
hostname: "{{ lookup('env', 'VCENTER_HOST') }}"
username: "{{ lookup('env', 'VCENTER_USER') }}"
password: "{{ lookup('env', 'VCENTER_PASS') }}"
validate_certs: false
with_nested_properties: true
keyed_groups:
  - key: config.guestId
    prefix: guest_
  - key: tags
    prefix: tag_
hostvar_expressions:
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

# Play 5: Patching (rolling 25%)
- name: OS patching
  hosts: all
  become: true
  serial: "25%"
  roles:
    - role: patching
      tags: [patch, maintenance]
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

Handles OS patching with rolling updates.

**Tasks:**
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
# Environment
env: "{{ lookup('env', 'ENV') | default('dev') }}"

# Common settings
ansible_user: ansible
ansible_become: true

# NTP
ntp_servers:
  - 0.pool.ntp.org
  - 1.pool.ntp.org

# Monitoring
azure_monitor_workspace_id: "{{ lookup('env', 'MONITOR_WORKSPACE_ID') }}"
```

## Tags Reference

| Tag | Roles | Purpose |
|-----|-------|---------|
| `common`, `base` | common | Base OS setup |
| `firewall`, `security` | firewall | Firewall configuration |
| `monitoring`, `observability` | monitoring | Azure Monitor |
| `web`, `nginx` | nginx_vhost | Web server |
| `patch`, `maintenance` | patching | OS updates |
| `arc` | arc_onboard | Azure Arc |

## Best Practices

1. **Use tags** - Enable selective execution
2. **Idempotent tasks** - Safe to run multiple times
3. **Use `no_log: true`** - Protect sensitive data in output
4. **Rolling updates** - Use `serial` for patching
5. **Check mode** - Test with `--check` first
6. **Fact caching** - Speed up repeated runs

## Next Steps

- [Azure Arc Integration](Azure-Arc-Integration.md) - Detailed Arc setup
- [Pipeline Reference](Pipeline-Reference.md) - Automated execution
- [Troubleshooting](Troubleshooting.md) - Common issues
