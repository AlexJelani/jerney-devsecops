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
   - Secret: `EKS_ADMIN_PRINCIPAL_ARN` (a secret so public run logs mask it), Jay's Identity Center role ARN, for the cluster's admin
     access entry. A secret can't be read back, so for a plan from the Mac find it with:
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

## Nightly destroy

`.github/workflows/nightly-destroy.yml` destroys `terraform/cluster` every night at about 02:07 Japan time,
without an approval click, and deletes database disks left by the cluster. All data in the cluster is lost.
Foundation and the state bucket stay.

- Keep the cluster longer: `gh variable set KEEP_CLUSTER_UNTIL --body 2027-01-05` (date in Japan time).
- See what would go: Actions → Nightly destroy → Run workflow, with `dry_run` on.
- GitHub emails Jay if a run fails. A failed run means the cluster may still be costing money.
- GitHub can start scheduled runs late, and turns schedules off after 60 days without repository activity.

One-time setup, in this order:

1. Create the GitHub environment `nightly-destroy`, limited to `main`, with no reviewer. Do this before the
   role exists: an environment without the branch rule would let any branch use the role.
2. Merge, then approve the foundation apply. It creates the role `jerney-tf-nightly-destroy`, which can only
   read and delete the cluster's own resources.
3. Save the role's ARN as the `nightly-destroy` environment secret `TF_NIGHTLY_DESTROY_ROLE_ARN`.
4. Run the workflow once with `dry_run` on.

## Teardown

If Argo CD was installed with `bootstrap_k8s=true`, first follow step 6 of the
[live check runbook](../docs/runbooks/phase7-live-check.md): GitHub can't reach the cluster API to remove it.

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
