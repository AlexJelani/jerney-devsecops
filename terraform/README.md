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

## kubectl access: the SSM tunnel host

The cluster's API endpoint is **private only** (no public EKS endpoint — CLAUDE.md safe mode), so
`terraform/cluster` also creates a tiny SSM "tunnel host" (`t4g.nano`, no SSH key, no public IP, no
inbound security group rule, about $0.004/hour, destroyed with the rest of the cluster) that
`kubectl` reaches through on your laptop:

1. Install the Session Manager plugin once: `brew install --cask session-manager-plugin`.
2. Read the exact command for this run from the `kubectl_tunnel_command` output (`terraform output
   kubectl_tunnel_command` in `terraform/cluster`, or from the HCP Terraform run), and start it in
   its own terminal tab — it holds the tunnel open:
   ```bash
   aws ssm start-session --profile dev --target <bastion-instance-id> \
     --document-name AWS-StartPortForwardingSessionToRemoteHost \
     --parameters '{"host":["<cluster-endpoint-host>"],"portNumber":["443"],"localPortNumber":["8443"]}'
   ```
3. Point `kubectl` at the tunnel instead of the real (unreachable from your laptop) endpoint:
   ```bash
   aws eks update-kubeconfig --name jerney-dev --region us-east-1 --profile dev
   kubectl config set-cluster "$(kubectl config current-context)" \
     --server=https://127.0.0.1:8443 --tls-server-name=<cluster-endpoint-host>
   kubectl get nodes
   ```
   `--tls-server-name` keeps TLS verification against the cluster's real certificate even though
   you're connecting to `127.0.0.1`.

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
