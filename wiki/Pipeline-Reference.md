# Pipeline Reference

Complete reference for the Azure DevOps CI/CD pipeline that automates infrastructure deployment.

## Pipeline Overview

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                           Pipeline Flow                                      │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                              │
│   PR to main          Push to main                                          │
│       │                    │                                                 │
│       ▼                    ▼                                                 │
│   ┌─────────┐         ┌─────────┐                                           │
│   │Validate │         │Validate │                                           │
│   └────┬────┘         └────┬────┘                                           │
│        │                   │                                                 │
│        ▼                   ▼                                                 │
│   ┌─────────┐         ┌─────────┐                                           │
│   │  Plan   │         │  Plan   │                                           │
│   └────┬────┘         └────┬────┘                                           │
│        │                   │                                                 │
│        ▼                   ▼                                                 │
│     (stops)           ┌─────────┐  ← Manual Approval (prod)                 │
│                       │  Apply  │                                           │
│                       └────┬────┘                                           │
│                            │                                                 │
│                            ▼                                                 │
│                       ┌──────────┐                                          │
│                       │Arc Onbrd │                                          │
│                       └────┬─────┘                                          │
│                            │                                                 │
│                            ▼                                                 │
│                       ┌──────────┐                                          │
│                       │Configure │                                          │
│                       └──────────┘                                          │
│                                                                              │
└─────────────────────────────────────────────────────────────────────────────┘
```

## Triggers

### Push Trigger

```yaml
trigger:
  branches:
    include:
      - main
  paths:
    include:
      - terraform/*
      - ansible/*
```

Only triggers when:
- Push is to `main` branch
- Changes are in `terraform/` or `ansible/` directories

### PR Trigger

```yaml
pr:
  branches:
    include:
      - main
  paths:
    include:
      - terraform/*
      - ansible/*
```

PRs targeting main run Validate + Plan stages only.

## Variables

### Variable Group (Key Vault Linked)

```yaml
variables:
  - group: kv-secrets
```

Secrets pulled from Azure Key Vault:
| Secret Name | Purpose |
|-------------|---------|
| `arm-client-id` | Azure SP client ID |
| `arm-client-secret` | Azure SP secret |
| `arm-tenant-id` | Azure tenant ID |
| `arm-subscription-id` | Azure subscription |
| `vcenter-host` | vCenter FQDN |
| `vcenter-user` | vCenter service account |
| `vcenter-password` | vCenter password |
| `arc-sp-id` | Arc onboarding SP ID |
| `arc-sp-secret` | Arc onboarding SP secret |
| `tf-state-storage-account` | Terraform state storage |

### Pipeline Variables

```yaml
variables:
  - name: TF_WORKSPACE
    value: prod
  - name: TF_WORKING_DIR
    value: terraform
  - name: ANSIBLE_WORKING_DIR
    value: ansible
```

## Stages

### Stage 1: Validate

**Purpose:** Syntax checks, no infrastructure changes

**Jobs:**
1. Terraform init
2. Terraform validate
3. Terraform fmt -check
4. Ansible lint
5. Ansible syntax check

```yaml
- stage: Validate
  displayName: "1 — Validate code"
  jobs:
    - job: ValidateAll
      steps:
        - script: terraform init ...
        - script: terraform validate
        - script: terraform fmt -check -recursive
        - script: ansible-lint .
        - script: ansible-playbook site.yml --syntax-check
```

### Stage 2: Plan

**Purpose:** Generate Terraform plan (dry run)

**Depends on:** Validate (must pass)

**Jobs:**
1. Terraform init
2. Select/create workspace
3. Terraform plan (saved to file)
4. Publish plan artifact

```yaml
- stage: Plan
  displayName: "2 — Terraform plan"
  dependsOn: Validate
  jobs:
    - job: TerraformPlan
      steps:
        - script: terraform init ...
        - script: terraform workspace select $(TF_WORKSPACE) || terraform workspace new $(TF_WORKSPACE)
        - script: terraform plan -var-file=environments/$(TF_WORKSPACE).tfvars -out=$(Build.ArtifactStagingDirectory)/tfplan
        - publish: $(Build.ArtifactStagingDirectory)/tfplan
          artifact: tfplan
```

### Stage 3: Apply

**Purpose:** Execute Terraform plan

**Depends on:** Plan (must pass)

**Condition:** Only runs from main branch

**Environment:** prod (requires approval)

```yaml
- stage: Apply
  displayName: "3 — Terraform apply"
  dependsOn: Plan
  condition: and(succeeded(), eq(variables['Build.SourceBranch'], 'refs/heads/main'))
  jobs:
    - deployment: TerraformApply
      environment: prod  # Approval gate here
      strategy:
        runOnce:
          deploy:
            steps:
              - download: current
                artifact: tfplan
              - script: terraform apply -input=false $(Pipeline.Workspace)/tfplan/tfplan
              - script: terraform output -json > tf_outputs.json
              - publish: tf_outputs.json
                artifact: tf_outputs
```

### Stage 4: Arc Onboard

**Purpose:** Install Azure Arc agent on new VMware VMs

**Depends on:** Apply (must pass)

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
            VMWARE_IPS=$(jq -r '.vmware_vm_ips.value // [] | join(",")' tf_outputs.json)
            if [ -n "$VMWARE_IPS" ]; then
              ansible-playbook onboard_arc.yml -i "$VMWARE_IPS,"
            fi
```

### Stage 5: Configure

**Purpose:** Run Ansible configuration on all hosts

**Depends on:** ArcOnboard (must pass)

```yaml
- stage: Configure
  displayName: "5 — Ansible configure"
  dependsOn: ArcOnboard
  jobs:
    - job: AnsibleConfigure
      steps:
        - script: ansible-galaxy collection install -r requirements.yml
        - script: ansible-playbook site.yml -i inventory/ -e "env=$(TF_WORKSPACE)"
```

## Agent Pool

```yaml
pool:
  name: self-hosted-infra
```

**Requirements:**
- Must reach vCenter (port 443)
- Must reach Azure APIs (HTTPS)
- Must have installed: Terraform, Ansible, Python, jq
- Must have SSH key for VM access

## Environment Approvals

Configure in Azure DevOps:

1. Pipelines → Environments → `prod`
2. More actions → Approvals and checks
3. Add → Approvals
4. Select approvers
5. Set timeout and instructions

## Artifacts

| Artifact | Stage | Contents |
|----------|-------|----------|
| `tfplan` | Plan | Binary Terraform plan file |
| `tf_outputs` | Apply | JSON with Terraform outputs |

## Environment Variables

### Terraform Authentication

```yaml
env:
  ARM_CLIENT_ID: $(arm-client-id)
  ARM_CLIENT_SECRET: $(arm-client-secret)
  ARM_TENANT_ID: $(arm-tenant-id)
  ARM_SUBSCRIPTION_ID: $(arm-subscription-id)
```

### Ansible VMware Inventory

```yaml
env:
  VCENTER_HOST: $(vcenter-host)
  VCENTER_USER: $(vcenter-user)
  VCENTER_PASS: $(vcenter-password)
```

### Ansible Azure Inventory

```yaml
env:
  AZURE_SUBSCRIPTION_ID: $(arm-subscription-id)
  AZURE_CLIENT_ID: $(arm-client-id)
  AZURE_SECRET: $(arm-client-secret)
  AZURE_TENANT: $(arm-tenant-id)
```

## Common Operations

### Run Pipeline Manually

1. Pipelines → Select pipeline → Run pipeline
2. Choose branch
3. Set variables (optional override)

### Skip Stages

Use conditions in the YAML or cancel stages in the UI.

### View Plan Output

1. Go to pipeline run
2. Click Plan stage → TerraformPlan job
3. View "Terraform plan" step output

### Retry Failed Stage

1. Go to failed run
2. Click "Rerun failed jobs"

## Troubleshooting

### Stage Skipped

Check the `condition:` - Apply only runs from main branch.

### Approval Timeout

Default is 30 days. Configure in Environment settings.

### Agent Not Available

Verify self-hosted agent is running and pool name matches.

### Secrets Not Found

Ensure variable group is linked to the correct Key Vault and secrets are authorized.

## Best Practices

1. **Review plan output** before approving Apply
2. **Use branch policies** to require PR reviews
3. **Set up notifications** for pipeline failures
4. **Rotate service principal** credentials periodically
5. **Tag builds** with environment and version

## Next Steps

- [Troubleshooting](Troubleshooting.md) - Common issues and solutions
