# Terraform (Phase 3)

All AWS infrastructure for this project is code, with no long-lived AWS access keys anywhere.
State lives in an S3 bucket in this account; plans and applies run in GitHub Actions
([`.github/workflows/terraform.yml`](../.github/workflows/terraform.yml)) through GitHub OIDC.

| Root | Lifecycle | Runs where | Holds |
| --- | --- | --- | --- |
| `terraform/state-backend` | Applied once, then rarely | Locally, by Jay only | The state bucket (versioned, SSE-KMS, TLS-only, no public access, access-logged), its KMS key and its log bucket |
| `terraform/foundation` | Stays up | GitHub Actions | GitHub OIDC provider and roles (supply chain, Terraform plan, Terraform apply), ECR repos, KMS keys |
| `terraform/cluster` | Destroyed after each working session | GitHub Actions | VPC, one NAT gateway, EKS Auto Mode cluster, SSM tunnel host |

Locking uses Terraform's S3-native lock file (`use_lockfile`, Terraform 1.10+): no DynamoDB table.

### Why not HCP Terraform any more

This project ran on HCP Terraform until HashiCorp disclosed unauthorized access inside the HCP
Terraform environment in December 2026 and suspended the service. HCP held the state and could
mint OIDC tokens for a role with broad rights in this account. The response (CloudTrail review,
removing a dormant admin role, a deny-all on the HCP role) is in
[`docs/incidents/2026-12-10-hcp-terraform.md`](../docs/incidents/2026-12-10-hcp-terraform.md). Keeping state and runs inside this account and GitHub removes the
third party from the trust chain.

## How a change runs

| Trigger | What happens |
| --- | --- |
| Pull request touching `terraform/foundation` or `terraform/cluster` | Plan both roots with the **read-only** plan role (`jerney-tf-plan`). The job summary lists every resource change. |
| Merge to `main` touching `terraform/foundation` | Plan, then wait for Jay's approval on the `terraform-apply` environment, then apply. |
| Actions → Terraform → Run workflow (`cluster`, `apply` or `destroy`) | Plan, wait for approval, apply. This is how the cluster goes up and down each session. |

The apply job re-plans and refuses to apply if its change set differs from the one shown in the
plan job Jay approved (a digest of actions and addresses).

The two roles, from `terraform/foundation/oidc-terraform-ci.tf`:

- **`jerney-tf-plan`**: `ReadOnlyAccess`, plus read on the state bucket and write on lock files
  only. Explicitly denied `kms:Decrypt` on every key except the state key, and denied reading
  this account's SSM parameters and Secrets Manager values. Trusts pull requests and `main`.
- **`jerney-tf-apply`**: `PowerUserAccess` plus IAM limited to `jerney-*` roles, policies and
  instance profiles. Explicitly denied editing itself and tampering with the state bucket or key.
  Trusts only the `terraform-apply` environment's OIDC subject.

## One-time setup: moving off HCP Terraform

Every AWS step is plan first, then apply only after Jay's yes (CLAUDE.md safe mode). Use
Terraform 1.10 or newer locally, with the `dev` Identity Center profile.

1. **State bucket** (local, once). The backend block points at the bucket it is about to create,
   so the first apply uses local state, then moves it into the bucket:
   ```bash
   cd terraform/state-backend
   printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf   # git-ignored
   terraform init && terraform plan        # review, then:
   terraform apply
   rm backend_override.tf
   terraform init -migrate-state           # answer yes: local state -> S3
   rm -f terraform.tfstate terraform.tfstate.backup
   ```
2. **Foundation** (local, once). Its state is rebuilt from what exists in AWS
   (`foundation/imports.tf`), not copied from HCP. The same apply creates the two Terraform CI
   roles and drops the HCP role from the code:
   ```bash
   cd terraform/foundation
   terraform init -reconfigure && terraform plan   # expect: imports, the new CI roles; nothing destroyed
   terraform apply
   ```
   The old `jerney-hcp-terraform` role is not in the new state, so Terraform leaves it alone.
   Delete it by hand once the new workflow works (it already carries a deny-all policy).
3. **GitHub** (repo settings):
   - Environment `terraform-apply`: required reviewer `@AlexJelani`, deployment branches limited
     to `main`.
   - Secrets: `TF_PLAN_ROLE_ARN` and `TF_APPLY_ROLE_ARN` (the foundation outputs
     `terraform_plan_role_arn` and `terraform_apply_role_arn`).
   - Variable: `EKS_ADMIN_PRINCIPAL_ARN`, Jay's Identity Center role ARN, for the cluster's admin
     access entry. Find it with:
     ```bash
     aws iam list-roles --query "Roles[?contains(RoleName,'AdministratorAccess')].Arn" --profile dev
     ```
4. **Cluster**: Actions → Terraform → Run workflow → `cluster`, `apply`. When it finishes, follow
   "kubectl access" below.
5. Clean up: delete `foundation/imports.tf` and the `removed` block in `foundation/ssm.tf` in a
   follow-up PR; delete the HCP workspaces and revoke every HCP token once HCP is back.

Changes to the apply role itself (`jerney-tf-apply`) also run locally: the role is denied editing
itself, so a compromised workflow can't widen its own permissions.

### The Snyk token

The `/devsecops/snyk-token` parameter is managed outside Terraform, so its value never lands in
state (Terraform stores a SecureString's decrypted value in state on every refresh). Set or rotate
it with:
```bash
read -rs "SNYK?Snyk token (hidden): " && echo && \
aws ssm put-parameter --profile dev --region us-east-1 --name /devsecops/snyk-token \
  --type SecureString --key-id alias/jerney-eks-secrets --overwrite \
  --value "$SNYK" --query Version --output text && unset SNYK
```

## Two accounts: DEVELOPMENT and PRODUCTION

The AWS organization has two workload accounts, reached through IAM Identity Center. They are
shared by all of Jay's cloud, DevSecOps and SRE projects, not only Jerney.

| Account | ID | Jay's roles | What runs there |
| --- | --- | --- | --- |
| DEVELOPMENT | 084847996020 | `ReadOnlyAccess` (everyday), `AdministratorAccess` (changes) | Everything first: pull request plans, applies from `main`, the cluster for each working session |
| PRODUCTION | 478043880425 | `ReadOnlyAccess` only | Promotions, run by hand from the workflow and approved in `terraform-apply-prod` |

Agents (Hermes, the AWS MCP connector) stay read-only and in DEVELOPMENT.

Local profiles (`~/.aws/config`, no keys): `dev-read`, `dev-admin` and `prod-read`, all through
one `sso-session`. Older commands in this file use `--profile dev`, which is `dev-admin`.

### How a change reaches prod

1. Pull request: plans against **dev** (read-only plan role). Merge: applies `foundation` to dev
   after approval in `terraform-apply`.
2. Test in dev.
3. Actions → Terraform → Run workflow → target **prod**, same stack, `plan` and then `apply`.
   The run uses prod's own roles and state bucket and waits for approval in
   `terraform-apply-prod`. Nobody changes prod by hand.

Everything that differs between the accounts is a variable whose default is dev's value, so dev
runs are unchanged:

| Setting | dev | prod |
| --- | --- | --- |
| State bucket (`state_bucket_name`, backend `bucket`) | `jerney-devsecops-tfstate` | `jerney-devsecops-tfstate-prod` (S3 names are global) |
| Apply environment (`apply_environment`) | `terraform-apply` | `terraform-apply-prod` |
| Plan / apply role secrets | `TF_PLAN_ROLE_ARN`, `TF_APPLY_ROLE_ARN` | `TF_PLAN_ROLE_ARN_PROD`, `TF_APPLY_ROLE_ARN_PROD` |
| EKS admin variable | `EKS_ADMIN_PRINCIPAL_ARN` | `EKS_ADMIN_PRINCIPAL_ARN_PROD` |

### Bootstrapping PRODUCTION (once, by Jay)

The plan and apply roles are created by `foundation` itself, so its first prod apply runs
locally. This needs admin in PRODUCTION for about an hour: assign yourself
`AdministratorAccess` on PRODUCTION in Identity Center, add a `prod-admin` profile, and remove
the assignment when step 3 is done. Plan first and read the plan before each apply (CLAUDE.md).

1. **State bucket** (same steps as dev's, with prod's bucket name):
   ```bash
   cd terraform/state-backend
   printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf   # git-ignored
   export AWS_PROFILE=prod-admin
   terraform init -reconfigure
   terraform plan  -var state_bucket_name=jerney-devsecops-tfstate-prod     # review, then:
   terraform apply -var state_bucket_name=jerney-devsecops-tfstate-prod
   rm backend_override.tf
   terraform init -migrate-state -backend-config="bucket=jerney-devsecops-tfstate-prod"
   rm -f terraform.tfstate terraform.tfstate.backup
   ```
2. **Foundation** (prod's OIDC provider, ECR, KMS and its own plan/apply roles):
   ```bash
   cd ../foundation
   terraform init -reconfigure -backend-config="bucket=jerney-devsecops-tfstate-prod"
   terraform plan  -var state_bucket_name=jerney-devsecops-tfstate-prod -var apply_environment=terraform-apply-prod
   terraform apply -var state_bucket_name=jerney-devsecops-tfstate-prod -var apply_environment=terraform-apply-prod
   terraform output    # terraform_plan_role_arn, terraform_apply_role_arn
   ```
   `foundation/imports.tf` adopts resources that already existed in dev. In prod nothing exists
   yet: if the plan shows an import it can't find, comment that block out locally for this run
   (don't commit it) and say so in the PR that removes `imports.tf` (#43).
3. **GitHub** (repo settings):
   - Environment `terraform-apply-prod`: required reviewer `@AlexJelani`, deployment branches
     limited to `main`.
   - Secrets `TF_PLAN_ROLE_ARN_PROD` and `TF_APPLY_ROLE_ARN_PROD` (the outputs above).
   - Variable `EKS_ADMIN_PRINCIPAL_ARN_PROD`: your Identity Center role ARN in prod, from
     `aws iam list-roles --query "Roles[?contains(RoleName,'AWSReservedSSO')].Arn" --profile prod-read`.
4. Remove your `AdministratorAccess` assignment on PRODUCTION. From here on, prod changes go
   through the workflow.

## kubectl access: the SSM tunnel host

The cluster's API endpoint is **private only** (no public EKS endpoint — CLAUDE.md safe mode), so
`terraform/cluster` also creates a tiny SSM "tunnel host" (`t4g.nano`, no SSH key, no public IP, no
inbound security group rule, about $0.004/hour, destroyed with the rest of the cluster) that
`kubectl` reaches through on your laptop:

1. Install the Session Manager plugin once: `brew install --cask session-manager-plugin`.
2. Read the exact command for this run from the `kubectl_tunnel_command` output (`terraform output
   kubectl_tunnel_command` in `terraform/cluster`, or from the Apply job's log), and start it in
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

At the end of each working session: Actions → Terraform → Run workflow → `cluster`, `destroy`.
Read the destroy plan in the Plan job's summary, then approve. `terraform/foundation` (OIDC roles,
ECR, KMS) and the state bucket stay up between sessions; together they cost about $3/month (KMS
keys) while idle.

## Checkov exceptions in this phase

See `security/exceptions.yaml`. `CKV_TF_1` (module source should be a commit hash) is excepted for
the `terraform-aws-modules/*` registry sources, pinned instead by `~>` plus the committed
`.terraform.lock.hcl`. Three IAM-policy checks on the KMS key policies in
`foundation/kms.tf` are excepted because they're resource-based key policies, where `*` means
"this key", not an identity-based policy granting access to every resource.
