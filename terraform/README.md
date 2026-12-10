# Terraform (Phase 3)

All AWS infrastructure for this project is code, with no long-lived AWS access keys anywhere.
State lives in **S3 + DynamoDB** (`terraform/bootstrap`), and plans/applies run as **GitHub
Actions** jobs via OIDC (`.github/workflows/terraform.yml`) - moved off HCP Terraform in
December 2026 after HashiCorp's own HCP Terraform environment had a security incident (see
`docs/runbooks/`). Three directories:

| Directory | Lifecycle | Holds |
| --- | --- | --- |
| `terraform/bootstrap` | Applied once, locally, never again | The S3 state bucket and DynamoDB lock table that the other two use |
| `terraform/foundation` | Stays up | OIDC roles (GitHub Actions supply-chain + Terraform plan/apply), ECR repos, KMS keys, the Snyk token SSM parameter |
| `terraform/cluster` | Destroyed after each working session | VPC, one NAT gateway, EKS Auto Mode cluster |

`foundation` and `cluster` apply only from the `terraform-apply` GitHub Environment, which has
Jay set as a required reviewer in repo Settings > Environments - every apply stops there for a
human to read the plan (shown in the job summary) before anything is created, changed or
destroyed.

## One-time setup (Jay)

1. **Bootstrap the state backend** (local, your own AWS session - this is the one Terraform
   directory with no remote backend, since it creates the thing the others store state in):
   ```bash
   cd terraform/bootstrap && terraform init && terraform plan   # review with Claude first
   terraform apply                                              # your `dev` AWS profile
   terraform output state_bucket_name                            # note both outputs
   terraform output lock_table_name
   ```
   Back up `terraform/bootstrap/terraform.tfstate` somewhere outside the repo - it's the only
   record of the bucket/table (this directory has no remote backend by design).
2. For `foundation` and `cluster`, copy `backend.hcl.example` to `backend.hcl` (gitignored) in
   each directory and fill in the two outputs above, then:
   ```bash
   cd terraform/foundation && terraform init -backend-config=backend.hcl
   ```
3. **Bootstrap the OIDC trust**, same reasoning as before: `foundation` creates the IAM roles
   GitHub Actions itself will use for every later Terraform run, so its first apply can't use
   them yet - run it with your own Identity Center session (`terraform plan` then `terraform
   apply` from your Mac).
4. In repo Settings > Secrets and variables > Actions > Variables, set:
   - `AWS_TF_PLAN_ROLE_ARN` = `github_actions_tf_plan_role_arn` output
   - `AWS_TF_APPLY_ROLE_ARN` = `github_actions_tf_apply_role_arn` output
   - `TF_STATE_BUCKET` = the bootstrap `state_bucket_name` output
   - `TF_STATE_LOCK_TABLE` = the bootstrap `lock_table_name` output
5. In repo Settings > Environments, create `terraform-apply` with Jay as a required reviewer.
6. Repeat step 2's `terraform init -backend-config=backend.hcl` for `terraform/cluster`.

### Old setup (HCP Terraform, retired)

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

At the end of each working session, run the `Terraform (foundation / cluster)` workflow from the
Actions tab (`workflow_dispatch`): directory `cluster`, action `destroy`. It still stops at the
`terraform-apply` Environment for Jay's approval and shows the destroy plan in the job summary
before anything is torn down. `foundation` (OIDC roles, ECR, KMS, SSM) stays up between sessions —
it holds nothing that costs money while idle.

## Checkov exceptions in this phase

See `security/exceptions.yaml`. `CKV_TF_1` (module source should be a commit hash) is excepted for
the `terraform-aws-modules/*` registry sources, pinned instead by `~>` plus the committed
`.terraform.lock.hcl`. IAM-policy checks on the KMS key policies in `foundation/kms.tf` and
`bootstrap/main.tf` are excepted because they're resource-based key policies, where `*` means
"this key", not an identity-based policy granting access to every resource. A couple of S3 checks
on the state and log buckets (event notifications, cross-region replication) are excepted as
overkill for a single-region personal project with no other readers; versioning already covers
the realistic failure modes. The log bucket uses SSE-S3 instead of SSE-KMS (excepted) since S3's
log delivery service can't write to a KMS-encrypted bucket without extra grants. `CKV_GHA_7`
(workflow_dispatch inputs) is excepted for both `hcp-cluster-run.yml` and `terraform.yml`, whose
inputs are closed choice lists, never interpolated into a shell command.
