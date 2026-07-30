# Troubleshooting

Common issues and solutions for the hybrid automation platform.

## Terraform Issues

### State Lock Error

**Error:**
```
Error: Error acquiring the state lock
Lock Info: ID: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

**Cause:** Previous run crashed or was cancelled, leaving state locked.

**Solution:**
```bash
terraform force-unlock xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

### Provider Authentication Failed

**Error:**
```
Error: Error building AzureRM Client: Authenticating using the Azure CLI is not supported
```

**Cause:** ARM environment variables not set.

**Solution:**
```bash
export ARM_CLIENT_ID="<from-keyvault>"
export ARM_CLIENT_SECRET="<from-keyvault>"
export ARM_TENANT_ID="<from-keyvault>"
export ARM_SUBSCRIPTION_ID="<from-keyvault>"
```

### vSphere Connection Failed

**Error:**
```
Error: ServerFaultCode: Cannot complete login due to an incorrect user name or password
```

**Cause:** Invalid vCenter credentials or service account locked.

**Solution:**
1. Verify credentials in Key Vault
2. Test login in vCenter web UI
3. Check service account status in vCenter

### Resource Already Exists

**Error:**
```
Error: A resource with the ID "..." already exists
```

**Cause:** Resource was created outside Terraform or state is out of sync.

**Solution:**
```bash
# Import existing resource into state
terraform import azurerm_resource_group.main /subscriptions/.../resourceGroups/hybrid-prod-rg

# Or remove from state if it shouldn't be managed
terraform state rm azurerm_resource_group.main
```

### Variable Not Found

**Error:**
```
Error: Reference to undeclared input variable
```

**Cause:** Variable used but not declared in variables.tf.

**Solution:** Add variable declaration or check for typos.

## Ansible Issues

### SSH Connection Failed

**Error:**
```
UNREACHABLE! => {"changed": false, "msg": "Failed to connect to the host via ssh"}
```

**Causes & Solutions:**

1. **Wrong SSH key:**
   ```bash
   ansible all -i inventory/ -m ping --private-key ~/.ssh/correct_key
   ```

2. **Host key verification:**
   ```ini
   # ansible.cfg
   [defaults]
   host_key_checking = False
   ```

3. **Wrong user:**
   ```bash
   ansible all -i inventory/ -m ping -u ansible
   ```

4. **Firewall blocking:**
   ```bash
   # On target VM
   sudo ufw allow 22
   ```

### Dynamic Inventory Empty

**Error:**
```
[WARNING]: provided hosts list is empty
```

**Cause:** Inventory plugin can't find hosts.

**Solutions:**

1. **Azure inventory - check credentials:**
   ```bash
   export AZURE_SUBSCRIPTION_ID="..."
   export AZURE_CLIENT_ID="..."
   export AZURE_SECRET="..."
   export AZURE_TENANT="..."

   ansible-inventory -i inventory/azure.yml --list
   ```

2. **VMware inventory - check connectivity:**
   ```bash
   export VCENTER_HOST="vcenter.corp.local"
   export VCENTER_USER="svc-terraform@vsphere.local"
   export VCENTER_PASS="..."

   ansible-inventory -i inventory/vmware.yml --list
   ```

3. **Check resource group filter:**
   ```yaml
   # inventory/azure.yml
   include_vm_resource_groups:
     - "hybrid-*-rg"  # Must match your RG names
   ```

### Module Not Found

**Error:**
```
ERROR! couldn't resolve module/action 'community.vmware.vmware_vm_inventory'
```

**Cause:** Required collection not installed.

**Solution:**
```bash
ansible-galaxy collection install -r requirements.yml --force
```

### Privilege Escalation Failed

**Error:**
```
fatal: [host]: FAILED! => {"msg": "Timeout when waiting for sudo password prompt"}
```

**Cause:** User can't sudo or requires password.

**Solution:**
```bash
# On target VM, add to sudoers
echo "ansible ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/ansible
```

## Pipeline Issues

### Agent Not Available

**Error:**
```
No agent found in pool 'self-hosted-infra' which satisfies the demands
```

**Cause:** Self-hosted agent is offline or pool name is wrong.

**Solutions:**
1. Check agent status in Azure DevOps → Project Settings → Agent Pools
2. Start the agent: `./run.sh` (Linux) or `.\run.cmd` (Windows)
3. Verify pool name in pipeline YAML matches

### Variable Group Not Found

**Error:**
```
Variable group 'kv-secrets' could not be found
```

**Solutions:**
1. Create variable group: Pipelines → Library → Variable Groups
2. Link to Key Vault
3. Authorize pipeline to use the variable group

### Secret Not Accessible

**Error:**
```
The secret 'arm-client-id' could not be retrieved
```

**Causes:**
1. Secret doesn't exist in Key Vault
2. Service connection lacks permission
3. Secret not authorized in variable group

**Solutions:**
```bash
# Check secret exists
az keyvault secret show --vault-name kv-automation-prod --name arm-client-id

# Grant access if needed
az keyvault set-policy --name kv-automation-prod \
  --spn <service-connection-sp-id> \
  --secret-permissions get list
```

### Approval Stuck

**Cause:** No approvers configured or approvers unavailable.

**Solution:**
1. Pipelines → Environments → prod → Approvals and checks
2. Add/change approvers
3. Set appropriate timeout

## Azure Arc Issues

### Agent Installation Failed

**Error:**
```
E: Unable to locate package azcmagent
```

**Cause:** Agent install script failed.

**Solution:**
```bash
# Manual installation
curl -sL https://aka.ms/azcmagent-linux -o /tmp/install_arc.sh
chmod +x /tmp/install_arc.sh
sudo bash /tmp/install_arc.sh
```

### Connection Failed

**Error:**
```
Failed to connect to Azure Arc. Error: AZCM0042
```

**Causes & Solutions:**

1. **Network connectivity:**
   ```bash
   curl -v https://management.azure.com
   curl -v https://login.microsoftonline.com
   ```

2. **Service Principal issues:**
   ```bash
   # Verify SP has correct role
   az role assignment list --assignee <sp-id> --output table

   # Required role: Azure Connected Machine Onboarding
   ```

3. **Resource group doesn't exist:**
   ```bash
   az group create --name rg-arc-machines --location westeurope
   ```

### Already Connected Error

**Error:**
```
The machine is already connected to a different Azure Arc resource
```

**Solution:**
```bash
# Disconnect first
sudo azcmagent disconnect

# Then reconnect
sudo azcmagent connect --resource-group ...
```

## VMware Issues

### Template Not Found

**Error:**
```
virtual machine template 'ubuntu22-template' was not found
```

**Cause:** Template name doesn't match or wrong datacenter.

**Solutions:**
1. Verify template exists in vCenter
2. Check datacenter and folder path
3. Ensure service account has read access to template

### Customization Failed

**Error:**
```
The guest customization for VM 'vm-prod-01' failed
```

**Causes:**
- VMware Tools not installed in template
- Perl not installed (RHEL)
- Cloud-init conflicting with vmware customization

**Solutions:**
```bash
# In template before converting
sudo apt install open-vm-tools -y  # Ubuntu
sudo yum install open-vm-tools -y  # RHEL

# Disable cloud-init network config
echo "network: {config: disabled}" | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
```

### IP Conflict

**Error:**
```
The IP address X.X.X.X is already in use
```

**Cause:** Static IP assigned to VM already exists on network.

**Solution:**
1. Update `vsphere_vm_ip_base` in tfvars to unused range
2. Or use DHCP instead of static IPs

## General Debugging

### Enable Verbose Logging

**Terraform:**
```bash
export TF_LOG=DEBUG
terraform apply
```

**Ansible:**
```bash
ansible-playbook site.yml -i inventory/ -vvvv
```

**Azure CLI:**
```bash
az --debug <command>
```

### Check Logs

**Self-hosted agent:**
```bash
cat ~/myagent/_diag/*.log
```

**Ansible:**
```bash
# Enable logging
export ANSIBLE_LOG_PATH=/tmp/ansible.log
```

**Azure Arc agent:**
```bash
sudo journalctl -u azcmagent -f
sudo cat /var/opt/azcmagent/log/azcmagent.log
```

### Test Connectivity

```bash
# Azure
az account show

# vCenter (from agent)
curl -k https://vcenter.corp.local/sdk

# Target Linux VMs
ssh -i ~/.ssh/ansible_id_rsa ansible@<vm-ip>

# Target Windows VMs (WinRM)
curl -k https://<vm-ip>:5986/wsman
```

## Windows Patching Issues

For Windows-specific issues (WinRM connection, snapshot creation, rollback, update failures), see the dedicated [Windows Patching Guide — Troubleshooting](Windows-Patching-Guide.md#troubleshooting) section.

## Getting Help

1. Check this troubleshooting guide
2. Review logs for specific error messages
3. Search Azure/VMware/Ansible documentation
4. Contact the infrastructure team with:
   - Error message
   - Pipeline run ID (if applicable)
   - Steps to reproduce
