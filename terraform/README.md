# Terraform (Phase 3)

All AWS infrastructure for this project is code, run from [HCP Terraform](https://app.terraform.io),
with no long-lived AWS access keys anywhere. Two workspaces, both under the `alexander-tech-inc`
org's Default Project (`prj-HbjMj3Qbgcj5DnYG`):

| Workspace | Directory | Lifecycle | Holds |
| --- | --- | --- | --- |
| `jerney-foundation` | `terraform/foundation` | Stays up | OIDC roles (GitHub Actions, HCP Terraform), ECR repos, KMS keys, the Snyk token SSM parameter |
| `jerney-cluster` | `terraform/cluster` | Destroyed after each working session | VPC, one NAT gateway, EKS Auto Mode cluster |

Both are **VCS-driven** workspaces linked to this repo and branch, with **manual apply**: every
run stops for a human to read the plan before anything is created, changed or destroyed.

## One-time setup (Jay)

1. In HCP Terraform, create both workspaces under Default Project, pointed at this repo and the
   working directories above. Manual apply, not auto-apply.
2. `jerney-cluster` needs one workspace variable, set as a **Terraform variable** (not sensitive,
   it's an ARN, not a secret): `jay_iam_principal_arn`. Find it with:
   ```bash
   aws iam list-roles --query "Roles[?contains(RoleName,'AdministratorAccess')].Arn" --profile dev
   ```
3. **Bootstrap the OIDC trust.** `foundation` creates the IAM role HCP Terraform itself will use
   for every later run (`hcp_terraform_role_arn`), so its first apply can't use that role yet — it
   has to run with your own Identity Center session:
   - Locally: `cd terraform/foundation && terraform init && terraform plan`, review it with Claude,
     then `terraform apply` with your `dev` AWS profile active.
   - Or: queue the first run from the HCP Terraform UI; it uses your account's own credentials the
     same way until dynamic credentials are turned on.
4. Once `jerney-foundation` has applied, open its workspace settings and set these environment
   variables so it (and `jerney-cluster`) use dynamic credentials from then on:
   - `TFC_AWS_PROVIDER_AUTH` = `true`
   - `TFC_AWS_RUN_ROLE_ARN` = the `hcp_terraform_role_arn` output
5. Set the real Snyk token (Terraform writes a placeholder on purpose, so the value never sits in
   a plan or state as something Terraform manages):
   ```bash
   aws ssm put-parameter --name /devsecops/snyk-token --type SecureString --overwrite \
     --value "<your Snyk token>" --profile dev
   ```
6. Apply `jerney-cluster`. When it finishes:
   ```bash
   aws eks update-kubeconfig --name jerney-dev --region us-east-1 --profile dev
   kubectl get nodes
   ```

## Open question: kubectl access

The cluster's API endpoint is **private only** (no public EKS endpoint — CLAUDE.md safe mode).
That keeps it off the internet, but it also means `kubectl` from your laptop needs a path into the
VPC: a small bastion host reachable through AWS Systems Manager Session Manager (no SSH key, no
public IP, no inbound security group rule) is the usual fit, and is cheap enough to add to the
`cluster` workspace later. Until that exists, `kubectl` only works from inside AWS (e.g. CloudShell)
or from HCP Terraform's own run environment. Decide this with Claude before the first real
`kubectl get nodes` check.

## Teardown

At the end of each working session:
```bash
cd terraform/cluster && terraform plan -destroy   # or trigger it from the HCP Terraform UI
```
Read the destroy plan, then apply it. `jerney-foundation` (OIDC roles, ECR, KMS, SSM) stays up
between sessions — it holds nothing that costs money while idle.

## Checkov exceptions in this phase

See `security/exceptions.yaml`. `CKV_TF_1` (module source should be a commit hash) is excepted for
the `terraform-aws-modules/*` registry sources, pinned instead by `~>` plus the committed
`.terraform.lock.hcl`. Three IAM-policy checks on the KMS key policies in
`foundation/kms.tf` are excepted because they're resource-based key policies, where `*` means
"this key", not an identity-based policy granting access to every resource.
