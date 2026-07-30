# Windows Patching Guide

This guide covers automated OS patching for Windows VMs discovered from vCenter. These VMs are **not managed by Terraform** — they are existing machines discovered dynamically via the VMware inventory plugin and patched over WinRM using a dedicated Azure DevOps pipeline.

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                        Azure DevOps Pipeline                                │
│   Schedule: Sunday 02:00 AM   |   Manual: Patch / Rollback / Cleanup       │
│                                                                             │
│   Stage 1: Discover  ──►  Stage 2: Snapshot  ──►  Stage 3: Wave 1 (Dev)    │
│                                                       │                     │
│                         Stage 7: Rollback ◄──    Stage 4: Wave 2 (Prod)    │
│                         (revert snapshots)            │                     │
│                                                  Stage 5: Wave 3 (Other)   │
│                                                       │                     │
│                         Stage 8: Cleanup         Stage 6: Validate          │
│                         (remove snapshots)                                  │
└──────────────────────────────────┬──────────────────────────────────────────┘
                                   │
         ┌─────────────────────────┼──────────────────────────┐
         ▼                         ▼                          ▼
┌──────────────┐      ┌──────────────────┐       ┌────────────────────┐
│   vCenter    │      │  Self-Hosted     │       │  Azure Key Vault   │
│  (inventory  │◄────►│  Build Agent     │◄─────►│  (credentials)     │
│  + snapshots)│      │                  │       │                    │
└──────┬───────┘      └────────┬─────────┘       └────────────────────┘
       │                       │
       │ discovers             │  WinRM (5986)
       │                       │
  ┌────▼────┐ ┌────────┐ ┌────▼───┐
  │ Win VM  │ │ Win VM │ │ Win VM │
  │ Wave 1  │ │ Wave 2 │ │ Wave 3 │
  │ (dev)   │ │ (prod) │ │(other) │
  └─────────┘ └────────┘ └────────┘
```

**Flow:**
1. **Discover** — `vmware.yml` inventory plugin queries vCenter for all powered-on VMs
2. **Group** — VMs with `guest.guestFamily == "windowsGuest"` are placed in the `windows` group
3. **Snapshot** — VMware snapshot is taken on each VM (rollback point)
4. **Wave 1** — Dev/Test VMs patched first (2 at a time)
5. **Wave 2** — Production VMs patched next (1 at a time, with approval gate)
6. **Wave 3** — Remaining untagged VMs patched last
7. **Validate** — Health check confirms all VMs are reachable
8. **Cleanup** — Snapshots removed after verification period (default: 7 days)

## Expected Outage & Timeline

### Per-VM Timing Breakdown

| Phase | Duration | VM Status | Downtime? |
|-------|----------|-----------|-----------|
| Snapshot creation | 1–2 min | Running | **No** — online during snapshot |
| Update download | 5–15 min | Running | **No** — background download |
| Update install | 5–20 min | Running | **No** — installs while online |
| Reboot (if needed) | 3–10 min | Rebooting | **YES — actual downtime** |
| Second-pass updates | 5–15 min | Running | **No** — online |
| Post-patch validation | 1 min | Running | **No** |

### Summary

| Metric | Estimate |
|--------|----------|
| **Total time per VM** | 20–60 minutes |
| **Actual downtime per VM** | **3–10 minutes** (reboot only) |
| **Wave 1 (Dev/Test)** | 2 VMs concurrently |
| **Wave 2 (Production)** | 1 VM at a time (serial) |
| **Total pipeline duration** (10 Windows VMs) | ~2–4 hours |

> **Note:** Not all updates require a reboot. Security-only patches (`CriticalUpdates` + `SecurityUpdates`) often do not require a reboot, reducing downtime to **zero** in many cases.

### Why Not All VMs at the Same Time?

The pipeline uses **rolling waves** to ensure:
- **No total outage** — at most 1–2 VMs are rebooting at any time
- **Early failure detection** — if a patch breaks Wave 1 (dev), Wave 2 (prod) never starts
- **Approval gates** — production patching requires manual approval in Azure DevOps
- **Blast radius control** — `max_fail_percentage: 0` on production stops the pipeline immediately if any VM fails

## Snapshots & Rollback

### How Snapshots Work

Before any patching begins, a VMware snapshot is taken on **every** target Windows VM via the vCenter API. This captures the VM's disk state as a rollback point.

```
Timeline:
  ┌──────────┐    ┌───────────┐    ┌──────────────┐    ┌────────────┐
  │ Snapshot  │───►│ Install   │───►│ Reboot       │───►│ Validate   │
  │ Created   │    │ Updates   │    │ (3-10 min)   │    │ Healthy?   │
  │ (rollback │    │ (online)  │    │              │    │            │
  │  point)   │    │           │    │              │    │ YES → Done │
  └──────────┘    └───────────┘    └──────────────┘    │ NO → ⚠     │
       ▲                                                └─────┬──────┘
       │                                                      │
       └──────────────── Rollback (revert snapshot) ──────────┘
```

### Snapshot Details

| Setting | Value | Notes |
|---------|-------|-------|
| Snapshot name | `pre-patch-YYYY-MM-DD` | Auto-generated with date |
| Memory dump | `false` | Disk only — faster, smaller |
| Quiesce filesystem | `true` | Consistent disk state (needs VMware Tools) |
| Retention | 7 days | Auto-cleanup after 7 days |

### Rollback Procedure

If patching causes issues on any VM, **revert to the pre-patch snapshot** to instantly restore the VM to its pre-patch state:

**Option A — Via Azure DevOps Pipeline (recommended):**
1. Go to **Pipelines** → **azure-pipelines-windows-patching** → **Run pipeline**
2. Set **Patching Action** = `rollback`
3. Optionally set **Limit to specific hosts** = `WIN-DB-01` (or leave empty for all)
4. Click **Run** → Approve when prompted
5. The pipeline reverts all targeted VMs to their `pre-patch-*` snapshot

**Option B — Via CLI (emergency):**
```bash
# Rollback ALL Windows VMs
ansible-playbook patch_windows.yml -i inventory/ \
  -e "snapshot_action=revert"

# Rollback a specific VM only
ansible-playbook patch_windows.yml -i inventory/ \
  -e "snapshot_action=revert" --limit "WIN-DB-01"
```

**Option C — Via vCenter UI:**
1. Open vCenter → Find the VM → **Snapshots** → **Manage Snapshots**
2. Select the `pre-patch-YYYY-MM-DD` snapshot
3. Click **Revert to**

### Snapshot Cleanup

Snapshots consume datastore space and degrade VM performance. Remove them after confirming VMs are stable:

```bash
# Remove snapshots older than 7 days
ansible-playbook patch_windows.yml -i inventory/ \
  -e "snapshot_action=cleanup"

# Or via pipeline: Run with patchingAction = "cleanup"
```

## Prerequisites

### On the Ansible Control Node

```bash
# 1. Install required Ansible collections
ansible-galaxy collection install -r requirements.yml

# 2. Install the Python WinRM library
pip install pywinrm

# 3. Install the VMware Python SDK (for vCenter inventory)
pip install pyVmomi
```

### On Each Windows VM

1. **VMware Tools must be installed and running** — required for the inventory plugin to read `guest.guestFamily` and `guest.ipAddress`.

2. **WinRM must be enabled over HTTPS (port 5986)**. Run the following in an elevated PowerShell on each VM:

```powershell
# Enable WinRM with HTTPS listener
winrm quickconfig -transport:https -force
Enable-PSRemoting -Force

# Allow WinRM through Windows Firewall
New-NetFirewallRule -Name "WinRM-HTTPS" -DisplayName "WinRM over HTTPS" `
    -Enabled True -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow

# Verify listener is active
winrm enumerate winrm/config/Listener
```

> **Note:** For lab/dev environments, you can use HTTP (port 5985) instead. Update `ansible_port` in `group_vars/windows.yml` accordingly.

3. **A local admin account** must exist for Ansible to authenticate. This is the account referenced by `WIN_ADMIN_USER` / `WIN_ADMIN_PASS`.

### Environment Variables

These must be set on the Ansible control node (or in the CI/CD pipeline):

| Variable | Purpose | Example |
|----------|---------|---------|
| `VCENTER_HOST` | vCenter FQDN or IP | `vcenter.corp.local` |
| `VCENTER_USER` | vCenter service account | `svc-ansible@vsphere.local` |
| `VCENTER_PASS` | vCenter password | *(from Key Vault)* |
| `WIN_ADMIN_USER` | Windows admin username | `ansible_svc` |
| `WIN_ADMIN_PASS` | Windows admin password | *(from Key Vault)* |

## File Structure

```
infrastructure/
├── azure-pipelines-windows-patching.yml   # Dedicated patching pipeline (scheduled)
└── ansible/
    ├── patch_windows.yml                  # Windows patching playbook (waves + snapshots)
    ├── inventory/
    │   └── vmware.yml                     # Dynamic inventory — creates "windows" group
    ├── group_vars/
    │   ├── all.yml                        # Shared variables (all hosts)
    │   └── windows.yml                    # WinRM connection + patching defaults
    └── roles/
        ├── win_patching/                  # Windows Update installation
        │   ├── defaults/main.yml          # Default variables
        │   └── tasks/main.yml             # Patching task workflow
        └── vmware_snapshot/               # VMware snapshot management (rollback)
            ├── defaults/main.yml          # Snapshot naming + retention settings
            └── tasks/main.yml             # Create / remove / revert / cleanup
```

## How Discovery Works

The `vmware.yml` inventory plugin queries vCenter and creates groups automatically:

```yaml
# vmware.yml — key sections for Windows discovery

properties:
  - guest.guestFamily                  # Returns "windowsGuest" or "linuxGuest"
  - guest.ipAddress                    # IP for WinRM connection

groups:
  windows: guest.guestFamily == "windowsGuest"
  linux: guest.guestFamily == "linuxGuest"

keyed_groups:
  - key: guest.guestFamily | default('unknown')
    prefix: os
    separator: "_"
```

**Resulting groups:**
- `windows` — all Windows VMs (used by `patch_windows.yml`)
- `linux` — all Linux VMs
- `os_windowsGuest` — same as `windows`, with prefix
- `os_linuxGuest` — same as `linux`, with prefix

### Verifying Discovery

```bash
# List all discovered hosts and their groups
ansible-inventory -i inventory/vmware.yml --list

# Show only Windows hosts
ansible-inventory -i inventory/vmware.yml --list | jq '.windows'

# Graph view of groups
ansible-inventory -i inventory/vmware.yml --graph
```

Expected output:
```
@all:
  |--@windows:
  |  |--WIN-WEB-01
  |  |--WIN-DB-01
  |  |--WIN-APP-01
  |--@linux:
  |  |--LNX-WEB-01
  |  |--LNX-APP-01
```

## Connection Configuration

Windows hosts connect via WinRM instead of SSH. All settings are in `group_vars/windows.yml` and apply automatically to every host in the `windows` group:

| Setting | Value | Notes |
|---------|-------|-------|
| `ansible_connection` | `winrm` | WinRM protocol |
| `ansible_port` | `5986` | HTTPS port (use 5985 for HTTP) |
| `ansible_winrm_transport` | `ntlm` | Use `kerberos` for AD-joined hosts |
| `ansible_winrm_server_cert_validation` | `ignore` | Set to `validate` in production |
| `ansible_user` | env `WIN_ADMIN_USER` | Local admin account |
| `ansible_password` | env `WIN_ADMIN_PASS` | Password from env/vault |

### Using Kerberos (Active Directory)

If your Windows VMs are domain-joined and you prefer Kerberos authentication:

```yaml
# group_vars/windows.yml
ansible_winrm_transport: kerberos
ansible_user: "DOMAIN\\ansible_svc"
```

Additional control-node setup:
```bash
pip install pywinrm[kerberos]
sudo apt install krb5-user    # or yum install krb5-workstation
```

## Patching Role — Task Workflow

The `win_patching` role executes these steps in order:

```
1. Pre-flight Checks
   ├── WinRM connectivity (win_ping)
   ├── Disk space check (≥ 5 GB on C:\)
   └── Windows Update service started (wuauserv)

2. Search Phase
   └── Search for available updates (state: searched)

3. Install Phase
   ├── Install updates (state: installed)
   └── Auto-reboot if required

4. Second Pass
   └── Re-run to catch chained/dependent updates

5. Reporting
   └── Display installed count + reboot status
```

## Variables Reference

All variables can be overridden via `-e` on the command line, in `group_vars/windows.yml`, or in host-specific vars.

| Variable | Default | Description |
|----------|---------|-------------|
| `win_patching_reboot_if_required` | `true` | Automatically reboot after updates if needed |
| `win_patching_reboot_timeout` | `600` | Seconds to wait for reboot to complete |
| `win_patching_categories` | `[CriticalUpdates, SecurityUpdates, UpdateRollups, Updates]` | Windows Update categories to install |
| `win_patching_reject_list` | `[]` | List of KB IDs to exclude (e.g., `['KB1234567']`) |
| `win_patching_log_path` | `C:\Windows\Temp\ansible_win_updates.log` | Path on the Windows VM for update logs |

### Update Categories

Available categories for `win_patching_categories`:

| Category | Description |
|----------|-------------|
| `CriticalUpdates` | Critical fixes for non-security bugs |
| `SecurityUpdates` | Security vulnerability patches |
| `UpdateRollups` | Monthly cumulative rollups |
| `Updates` | General updates |
| `DefinitionUpdates` | Antivirus/defender definitions |
| `FeaturePacks` | Windows feature additions |
| `ServicePacks` | Cumulative service packs |
| `Drivers` | Driver updates |

## Azure DevOps Pipeline

The patching pipeline is defined in `azure-pipelines-windows-patching.yml` — a **separate pipeline** from the main infra pipeline.

### Pipeline Setup in Azure DevOps

1. **Create the pipeline:**
   - Pipelines → New Pipeline → Azure Repos Git → Select repo
   - Choose "Existing Azure Pipelines YAML file"
   - Path: `/infrastructure/azure-pipelines-windows-patching.yml`

2. **Create environments with approval gates:**
   - Pipelines → Environments → New environment: `windows-patching`
   - Pipelines → Environments → New environment: `windows-patching-prod`
   - On `windows-patching-prod` → Approvals and checks → Add approvers

3. **Link Key Vault variable group:**
   - Pipelines → Library → Variable Groups → `kv-secrets`
   - Add secrets: `vcenter-host`, `vcenter-user`, `vcenter-password`, `win-admin-user`, `win-admin-pass`

### Schedule

The pipeline runs automatically every **Sunday at 02:00 AM**:

```yaml
schedules:
  - cron: "0 2 * * 0"                   # Sunday 02:00 AM
    displayName: "Weekly Windows Patching"
    branches:
      include:
        - main
    always: true                         # Run even if no code changes
```

To change the schedule, edit the `cron` expression in `azure-pipelines-windows-patching.yml`.

### Pipeline Stages

```
┌────────────┐   ┌────────────┐   ┌──────────┐   ┌──────────┐   ┌──────────┐   ┌──────────┐
│ 1.Discover │──►│ 2.Snapshot │──►│ 3.Wave 1 │──►│ 4.Wave 2 │──►│ 5.Wave 3 │──►│6.Validate│
│            │   │ (approval) │   │ Dev/Test │   │   Prod   │   │ Untagged │   │          │
│ List VMs   │   │ Pre-patch  │   │ serial:2 │   │ serial:1 │   │ serial:2 │   │ Health   │
│ from vCtr  │   │ snapshots  │   │          │   │(approval)│   │          │   │ check    │
└────────────┘   └────────────┘   └──────────┘   └──────────┘   └──────────┘   └──────────┘

Standalone stages (manual trigger only):
┌──────────────────┐   ┌──────────────────┐
│  7. ROLLBACK     │   │  8. CLEANUP      │
│  Revert to       │   │  Remove old      │
│  snapshots       │   │  snapshots       │
└──────────────────┘   └──────────────────┘
```

### Manual Pipeline Parameters

When running the pipeline manually, you can configure:

| Parameter | Options | Default | Description |
|-----------|---------|---------|-------------|
| **Patching Action** | `patch`, `rollback`, `cleanup`, `dryrun` | `patch` | What to do |
| **Target Wave** | `all`, `wave1`, `wave2`, `wave3` | `all` | Which VMs to target |
| **Patch Categories** | Full or Security-only | Full | Update categories |
| **Allow reboot** | Yes / No | Yes | Reboot after install |
| **Limit hosts** | Comma-separated hostnames | *(empty = all)* | Target specific VMs |

### Running the Pipeline Manually

**Normal patching (all waves):**
1. Pipelines → `azure-pipelines-windows-patching` → **Run pipeline**
2. Leave defaults → **Run**
3. Approve at Stage 2 (Snapshot) and Stage 4 (Production)

**Security-only patching on production:**
1. Run pipeline
2. Set: Action = `patch`, Wave = `wave2`, Categories = `CriticalUpdates,SecurityUpdates`
3. Approve when prompted

**Patch a single VM:**
1. Run pipeline
2. Set: Limit hosts = `WIN-DB-01`

**Emergency rollback:**
1. Run pipeline
2. Set: Action = `rollback`, Limit hosts = `WIN-DB-01` (or leave empty for all)
3. Approve when prompted

## Usage Examples (CLI)

For ad-hoc runs outside the pipeline:

### Patch All Windows VMs

```bash
ansible-playbook patch_windows.yml -i inventory/
```

### Security-Only Patching

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "win_patching_categories=['CriticalUpdates','SecurityUpdates']"
```

### Dry Run (Check What Would Be Installed)

```bash
ansible-playbook patch_windows.yml -i inventory/ --check
```

### Patch Specific Hosts Only

```bash
# Single host
ansible-playbook patch_windows.yml -i inventory/ --limit "WIN-WEB-01"

# Multiple hosts
ansible-playbook patch_windows.yml -i inventory/ --limit "WIN-WEB-01,WIN-DB-01"

# By datacenter group
ansible-playbook patch_windows.yml -i inventory/ --limit "windows:&dc_DC01"
```

### Skip Reboot (Install Only)

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "win_patching_reboot_if_required=false"
```

### Exclude Specific Updates

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "win_patching_reject_list=['KB5001234','KB5005678']"
```

### Run via site.yml (Together with Linux Patching)

```bash
# Run all plays including Windows patching
ansible-playbook site.yml -i inventory/

# Run only Windows patching via tag
ansible-playbook site.yml -i inventory/ --tags winpatch
```

### Verbose Output (Debugging)

```bash
ansible-playbook patch_windows.yml -i inventory/ -vvv
```

## Integration with site.yml

Windows patching is integrated into the master `site.yml` as **Play 6**:

| Play | Target | Role | Tag |
|------|--------|------|-----|
| Play 5 | `all:!windows` | `patching` (Linux) | `patch` |
| Play 6 | `windows` | `win_patching` | `winpatch`, `patch` |

The Linux patching role (`patching`) also contains a safety check that skips execution if it accidentally runs on a Windows host.

## Wave Assignment

VMs are assigned to waves based on their **vSphere `environment` tag**:

| Wave | vSphere Tag | Concurrency | Failure Behavior | Approval |
|------|-------------|-------------|------------------|----------|
| Wave 1 | `dev`, `test`, `staging` | 2 VMs at a time | Continue on failure | None |
| Wave 2 | `prod` | 1 VM at a time | **Stop immediately** | Required |
| Wave 3 | *(no environment tag)* | 2 VMs at a time | Continue on failure | None |

To assign a VM to a wave, tag it in vCenter:
1. Open vCenter → Right-click the VM → **Tags & Custom Attributes** → **Assign Tag**
2. Category: `environment`, Tag: `prod` (or `dev`, `test`, `staging`)

VMs without an `environment` tag will be patched in Wave 3.

## Troubleshooting

### WinRM Connection Refused

**Error:**
```
UNREACHABLE! => {"msg": "winrm connection error: HTTPSConnectionPool ... Max retries exceeded"}
```

**Solutions:**
1. Verify WinRM is enabled on the target VM:
   ```powershell
   winrm enumerate winrm/config/Listener
   ```
2. Check Windows Firewall allows port 5986:
   ```powershell
   Get-NetFirewallRule -Name "WinRM*" | Format-Table
   ```
3. Test connectivity from the control node:
   ```bash
   curl -k https://<vm-ip>:5986/wsman
   ```

### Authentication Failed (NTLM)

**Error:**
```
UNREACHABLE! => {"msg": "winrm connection error: the specified credentials were rejected by the server"}
```

**Solutions:**
1. Verify the `WIN_ADMIN_USER` and `WIN_ADMIN_PASS` environment variables are set
2. Ensure the account has local admin privileges on the target VM
3. For local accounts, use just the username (not `DOMAIN\user`)

### No Windows Hosts Found

**Error:**
```
[WARNING]: Could not match supplied host pattern, ignoring: windows
```

**Solutions:**
1. Check VMware Tools is running on Windows VMs (needed for `guest.guestFamily`)
2. Verify VMs are powered on (inventory filters `runtime.powerState == "poweredOn"`)
3. Test inventory discovery:
   ```bash
   ansible-inventory -i inventory/vmware.yml --list | jq '.windows'
   ```

### Updates Fail with Timeout

**Error:**
```
FAILED! => {"msg": "Timed out waiting for updates to install"}
```

**Solutions:**
1. Increase timeout: `-e "win_patching_reboot_timeout=1200"`
2. Check disk space on the target VM (minimum 5 GB required)
3. Check Windows Update log: `C:\Windows\Temp\ansible_win_updates.log`
4. Manually run Windows Update on the VM to rule out WSUS/proxy issues

### Disk Space Check Fails

**Error:**
```
FAILED! => {"msg": "Only 2.1 GB free on C:\\ — need at least 5 GB for patching."}
```

**Solution:** Free disk space on the target VM before patching. Consider running disk cleanup remotely:
```bash
ansible windows -i inventory/ -m ansible.windows.win_shell \
  -a "cleanmgr /sagerun:1" --limit "WIN-DB-01"
```

### Snapshot Creation Fails

**Error:**
```
FAILED! => {"msg": "Unable to create snapshot for VM 'WIN-DB-01': Insufficient space on datastore"}
```

**Solutions:**
1. Check datastore free space in vCenter
2. Remove old snapshots: `-e "snapshot_action=cleanup"`
3. Disable quiesce if VMware Tools is outdated: `-e "win_snapshot_quiesce=false"`

### Rollback / Revert Fails

**Error:**
```
FAILED! => {"msg": "Snapshot 'pre-patch-2026-07-30' not found"}
```

**Solutions:**
1. Verify the snapshot exists in vCenter UI → VM → Snapshots
2. Check the snapshot name matches — must start with `pre-patch-`
3. If snapshot was already cleaned up, it cannot be reverted — restore from backup instead

### Pipeline Approval Stuck

**Cause:** No approvers configured on the ADO environment.

**Solution:**
1. Pipelines → Environments → `windows-patching-prod`
2. Approvals and checks → Add approvers
3. Set timeout (e.g., 72 hours)

## Next Steps

- [Ansible Guide](Ansible-Guide.md) — Full Ansible setup and roles reference
- [Pipeline Reference](Pipeline-Reference.md) — CI/CD pipeline configuration
- [Troubleshooting](Troubleshooting.md) — General troubleshooting guide
- [Azure Arc Integration](Azure-Arc-Integration.md) — Onboarding VMs to Azure Arc

## Next Steps

- [Ansible Guide](Ansible-Guide.md) — Full Ansible setup and roles reference
- [Pipeline Reference](Pipeline-Reference.md) — CI/CD pipeline configuration
- [Troubleshooting](Troubleshooting.md) — General troubleshooting guide
- [Azure Arc Integration](Azure-Arc-Integration.md) — Onboarding VMs to Azure Arc
