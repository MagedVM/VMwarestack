# Windows Patching Guide

This guide covers automated OS patching for Windows VMs discovered from vCenter — specifically VMs **not managed by SCCM**. The solution complements SCCM rather than replacing it: SCCM handles the bulk of managed VMs, while this Ansible pipeline catches orphaned/unmanaged VMs and provides orchestration (snapshots, health checks, service draining) that SCCM cannot do.

**Scale:** Designed for 1000+ VMs (forks: 50, serial: 10%).

## How It Works with SCCM

```
┌──────────────────────────── vCenter (1000+ Windows VMs) ─────────────────────┐
│                                                                               │
│  ┌─────────────────────────────┐     ┌──────────────────────────────────┐     │
│  │  SCCM-Managed (~900 VMs)   │     │  SCCM-Unmanaged (~100 VMs)      │     │
│  │  • CcmExec service running  │     │  • No SCCM client installed      │     │
│  │  • Patched by SCCM ADRs    │     │  • Orphaned / shadow IT / new    │     │
│  │  • LEFT ALONE by Ansible   │     │  • PATCHED BY ANSIBLE            │     │
│  └─────────────────────────────┘     └──────────────────────────────────┘     │
│                                                                               │
│  ┌─────────────────────────────┐                                              │
│  │  SCCM-Broken (~10 VMs)     │                                              │
│  │  • CcmExec exists but dead  │                                              │
│  │  • Ansible attempts repair  │                                              │
│  └─────────────────────────────┘                                              │
└───────────────────────────────────────────────────────────────────────────────┘
```

**Decision logic per VM:**

| SCCM Status | Ansible Action | Snapshot? |
|-------------|---------------|-----------|
| **Managed** (CcmExec healthy) | Skip — SCCM handles it | No |
| **Unmanaged** (no CcmExec) | Patch via `win_updates` | Only if critical (DB, DC, Exchange) |
| **Broken** (CcmExec dead) | Attempt client repair | No |

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                        Azure DevOps Pipeline                                │
│   Schedule: Sunday 02:00 AM   |   Manual: Audit / Patch / Rollback         │
│                                                                             │
│   Stage 1: Audit              Stage 2: Patch              Stage 3: Report   │
│   ┌────────────────────┐      ┌────────────────────┐      ┌─────────────┐  │
│   │ Discover 1000+ VMs │─────►│ Snapshot critical  │─────►│ Compliance  │  │
│   │ Classify SCCM      │      │ Drain services     │      │ JSON report │  │
│   │ managed/unmanaged  │      │ Patch unmanaged    │      │ as artifact │  │
│   │                    │      │ Validate health    │      │             │  │
│   └────────────────────┘      │ Repair broken SCCM │      └─────────────┘  │
│                               └────────────────────┘                        │
│                                                                             │
│   Stage 4: Rollback (manual only)                                           │
│   ┌────────────────────────────────┐                                        │
│   │ Critical VMs → revert snapshot │                                        │
│   │ Others → wusa /uninstall KB    │                                        │
│   └────────────────────────────────┘                                        │
└──────────────────────────────┬──────────────────────────────────────────────┘
                               │
         ┌─────────────────────┼──────────────────────────┐
         ▼                     ▼                          ▼
┌──────────────┐  ┌──────────────────┐       ┌────────────────────┐
│   vCenter    │  │  Self-Hosted     │       │  Azure Key Vault   │
│  (inventory  │◄►│  Build Agent     │◄─────►│  (credentials)     │
│  + snapshots)│  │  (forks: 50)     │       │                    │
└──────────────┘  └────────┬─────────┘       └────────────────────┘
                           │ WinRM (5986)
              ┌────────────┼────────────────┐
              ▼            ▼                ▼
        ┌──────────┐ ┌──────────┐    ┌──────────┐
        │ Managed  │ │Unmanaged │    │  Broken  │
        │ (SCCM)  │ │(PATCHED) │    │ (REPAIR) │
        │ SKIP     │ │ serial:  │    │          │
        │          │ │  10%     │    │          │
        └──────────┘ └──────────┘    └──────────┘
```

**Playbook Phases:**
1. **Audit** — Discover all Windows VMs, check SCCM client (`CcmExec`) status, classify into groups
2. **Snapshot** — Take VMware snapshot on **critical unmanaged VMs only** (not all 1000)
3. **Pre-patch** — Drain services, baseline health check
4. **Patch** — Install Windows updates on **unmanaged VMs only** (10% at a time)
5. **Post-patch** — Restart services, validate health, verify critical services running
6. **Repair** — Attempt SCCM client repair on broken VMs
7. **Report** — Generate JSON compliance report

## Expected Outage & Timeline

### Per-VM Timing (Unmanaged VMs Only)

| Phase | Duration | VM Status | Downtime? |
|-------|----------|-----------|-----------|
| SCCM audit | 1–2 min | Running | **No** |
| Snapshot (critical only) | 1–2 min | Running | **No** |
| Service drain | 1–2 min | Draining | **Graceful** (planned) |
| Update download+install | 10–30 min | Running | **No** |
| Reboot (if needed) | 3–10 min | Rebooting | **YES — actual downtime** |
| Post-patch validation | 1–2 min | Running | **No** |

### Summary

| Metric | Estimate |
|--------|----------|
| **Total time per unmanaged VM** | 20–50 minutes |
| **Actual downtime per VM** | **3–10 minutes** (reboot only) |
| **VMs patched per batch** | 10% of unmanaged VMs |
| **SCCM-managed VMs** | **Zero downtime** (not touched) |
| **Total pipeline duration** (100 unmanaged VMs) | ~2–3 hours |

> **Key difference from patching all 1000 VMs:** Only ~100 unmanaged VMs are patched. The other ~900 managed VMs experience zero impact — SCCM handles them on its own schedule.

### Why Not All VMs at the Same Time?

- **10% serial batching** — at ~100 unmanaged VMs, that's ~10 VMs per batch
- **max_fail_percentage: 5%** — pipeline stops if more than 5% of VMs fail
- **Snapshots only on critical VMs** — avoids datastore pressure from 1000 snapshots

## Snapshots & Rollback

### Snapshot Strategy (Critical VMs Only)

Unlike the previous approach of snapshotting all VMs, this solution **only snapshots critical unmanaged VMs** (databases, domain controllers, Exchange servers) to avoid datastore pressure at scale.

VMs are considered "critical" if they have one of these vSphere `role` tags:
- `database`
- `domain_controller`
- `exchange`
- `sql`

```
1000+ Windows VMs
├── ~900 SCCM-managed → NO snapshot (SCCM handles rollback)
├── ~90  Unmanaged, non-critical → NO snapshot (KB uninstall for rollback)
└── ~10  Unmanaged, critical → SNAPSHOT (VMware snapshot for instant rollback)
```

### Rollback Options

| VM Type | Rollback Method | Speed | Impact |
|---------|----------------|-------|--------|
| Critical unmanaged | VMware snapshot revert | Instant (~2 min) | Full disk revert |
| Non-critical unmanaged | `wusa /uninstall /kb:XXXXX` | 5–10 min per KB | Surgical, keeps other changes |
| SCCM-managed | SCCM's own uninstall | Via SCCM console | Not our concern |

### Rollback Procedure

**Via Pipeline (recommended):**
1. Pipelines → `azure-pipelines-windows-patching` → **Run pipeline**
2. Set **Mode** = `rollback`
3. Set **KBs to uninstall** = `KB5001234,KB5005678` (for non-critical VMs)
4. Optionally set **Limit hosts** to target specific VMs
5. Approve when prompted

**Via CLI:**
```bash
# Rollback critical VMs (snapshot revert) + non-critical (KB uninstall)
ansible-playbook patch_windows.yml -i inventory/ \
  -e "patching_mode=rollback" \
  -e "rollback_kb_list=['KB5001234','KB5005678']"

# Rollback a specific critical VM only
ansible-playbook patch_windows.yml -i inventory/ \
  -e "patching_mode=rollback" --limit "WIN-SQL-01"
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
├── azure-pipelines-windows-patching.yml   # Dedicated pipeline (SCCM gap + orchestration)
└── ansible/
    ├── patch_windows.yml                  # Master playbook (8 phases)
    ├── ansible.cfg                        # forks=50 for 1000+ scale
    ├── inventory/
    │   └── vmware.yml                     # Dynamic inventory — creates "windows" group
    ├── group_vars/
    │   ├── all.yml                        # Shared variables (all hosts)
    │   └── windows.yml                    # WinRM connection + patching defaults
    └── roles/
        ├── sccm_compliance/               # NEW: Detect SCCM client, classify VMs
        │   ├── defaults/main.yml          # Critical VM tags, report paths
        │   └── tasks/main.yml             # Check CcmExec, group_by status
        ├── patch_orchestration/           # NEW: Pre/post-patch tasks (drain, validate)
        │   ├── defaults/main.yml          # Health check URLs, services to drain
        │   └── tasks/main.yml             # Stop services → patch → restart → validate
        ├── win_patching/                  # Windows Update installation
        │   ├── defaults/main.yml          # Update categories, timeouts
        │   └── tasks/main.yml             # win_updates with second pass
        └── vmware_snapshot/               # VMware snapshot (critical VMs only)
            ├── defaults/main.yml          # Naming, retention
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

2. **Create environment with approval gate:**
   - Pipelines → Environments → New environment: `windows-patching`
   - Add Approvals and checks → Add approvers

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
    always: true
```

### Pipeline Stages

```
┌─────────────────┐   ┌─────────────────────────┐   ┌──────────────┐
│ 1. Audit        │──►│ 2. Patch (approval)      │──►│ 3. Report    │
│                 │   │                           │   │              │
│ Discover VMs    │   │ Snapshot critical VMs     │   │ Publish JSON │
│ Check CcmExec   │   │ Drain services           │   │ artifact     │
│ Classify groups │   │ Patch unmanaged (10%)     │   │              │
│                 │   │ Validate + restart        │   │              │
│                 │   │ Repair broken SCCM        │   │              │
└─────────────────┘   └─────────────────────────┘   └──────────────┘

Standalone (manual only):
┌──────────────────────────────────────────┐
│  4. ROLLBACK                              │
│  Critical → revert snapshot              │
│  Others → wusa /uninstall specified KBs  │
└──────────────────────────────────────────┘
```

### Manual Pipeline Parameters

| Parameter | Options | Default | Description |
|-----------|---------|---------|-------------|
| **Mode** | `audit`, `patch`, `rollback` | `patch` | What to do |
| **Patch Categories** | Full or Security-only | Full | Update categories |
| **Allow reboot** | Yes / No | Yes | Reboot after install |
| **Limit hosts** | Comma-separated hostnames | *(empty = all)* | Target specific VMs |
| **KBs to uninstall** | Comma-separated KB IDs | *(empty)* | For rollback mode |

### Running the Pipeline

**Audit only (no changes, just report):**
1. Run pipeline → Set Mode = `audit` → Run

**Full patching:**
1. Run pipeline → Leave defaults → Run → Approve at Stage 2

**Emergency rollback:**
1. Run pipeline → Set Mode = `rollback`, KBs = `KB5001234,KB5005678` → Approve

## Usage Examples (CLI)

For ad-hoc runs outside the pipeline:

### Audit Only (No Changes)

```bash
ansible-playbook patch_windows.yml -i inventory/ -e "patching_mode=audit"
```

### Patch All Unmanaged Windows VMs

```bash
ansible-playbook patch_windows.yml -i inventory/
```

### Security-Only Patching

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "win_patching_categories=['CriticalUpdates','SecurityUpdates']"
```

### Patch Specific Hosts Only

```bash
ansible-playbook patch_windows.yml -i inventory/ --limit "WIN-WEB-01,WIN-APP-02"
```

### Skip Reboot (Install Only)

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "win_patching_reboot_if_required=false"
```

### Rollback (Snapshot + KB Uninstall)

```bash
ansible-playbook patch_windows.yml -i inventory/ \
  -e "patching_mode=rollback" \
  -e "rollback_kb_list=['KB5001234','KB5005678']"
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

## VM Classification

VMs are classified automatically based on **SCCM client status**, not manual wave assignment:

| Group | How Detected | What Happens |
|-------|-------------|--------------|
| `sccm_managed` | `CcmExec` service running + healthy | **Skipped** — SCCM patches these |
| `sccm_unmanaged` | No `CcmExec` service found | **Patched** by Ansible |
| `sccm_broken` | `CcmExec` exists but unhealthy | **Repair** attempted (`ccmsetup /remediate:client`) |
| `critical_vms` | vSphere tag `role` in: `database`, `domain_controller`, `exchange`, `sql` | **Snapshotted** before patching |

### Customizing Critical VM Tags

Edit `roles/sccm_compliance/defaults/main.yml`:
```yaml
critical_vm_tags:
  - database
  - domain_controller
  - exchange
  - sql
  - custom_critical_app          # Add your own
```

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
