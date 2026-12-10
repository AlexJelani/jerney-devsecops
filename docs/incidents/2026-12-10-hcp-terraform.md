# Incident: HCP Terraform vendor breach (2026-12-09/10)

**Status:** contained. Migration off HCP Terraform in progress (this PR).
**Impact on this project:** none found. No unauthorized AWS API activity.

## What happened

On 2026-12-09 at 16:11 UTC HashiCorp posted on status.hashicorp.com that it had "identified
unauthorized access within the HCP Terraform environment" and suspended HCP Terraform services.
This project ran its Terraform there: HCP held the state for `jerney-foundation` and
`jerney-cluster`, and HCP runs reached AWS by assuming an IAM role through OIDC.

No long-lived AWS keys existed to steal. The exposure was the OIDC trust itself: anyone able to
mint HCP workload tokens for this organization could assume that role.

## Timeline (UTC)

| Time | Event |
| --- | --- |
| 12-08 03:48 | Last session ends; cluster destroyed (HCP failed to save the final state: see `docs/runbooks/stale-state-2026-12-09.md`). |
| 12-09 14:06 | Last use of `jerney-hcp-terraform`: a refresh-only run from this repo's own workflow. Reads only. |
| 12-09 16:11 | HashiCorp discloses unauthorized access and suspends HCP Terraform. |
| 12-09 22:40 | Refresh-only runs from GitHub fail to reach HCP (connection timeouts). |
| 12-10 03:10 | Read-only review of AWS (below). |
| 12-10 03:12 | Dormant admin role `terraform-cloud-deployer-oidc` backed up and deleted. |
| 12-10 03:13 | Deny-all inline policy on `jerney-hcp-terraform`, revoking sessions issued before then. |

## What was checked

- **Running resources (cost):** no EKS clusters, EC2 instances, NAT gateways, Elastic IPs,
  non-default VPCs, load balancers or EBS volumes in us-east-1.
- **CloudTrail, `AssumeRoleWithWebIdentity`, since 12-07:** every assumption of
  `jerney-hcp-terraform` came from this organization's `jerney-foundation` or `jerney-cluster`
  workspaces. Each session's API calls were reviewed: all reads except one
  `iam:UpdateAssumeRolePolicy` on `jerney-github-actions` on 12-08, eight minutes after PR #30
  (which made exactly that change) merged. No use at all after 12-09 14:06.
- **Every role trusting `app.terraform.io`:** two. `jerney-hcp-terraform` (above), and
  `terraform-cloud-deployer-oidc`: `AdministratorAccess`, trusting *every* workspace of an older
  HCP organization, created before this project, never used.

## Actions taken

1. `terraform-cloud-deployer-oidc`: configuration backed up off-repo, `AdministratorAccess`
   detached, role deleted.
2. `jerney-hcp-terraform`: inline policy `incident-2026-12-10-deny-all` (deny `*`, plus deny for
   tokens issued before the change). Verified with the IAM policy simulator.
3. HCP Terraform replaced: state in an S3 bucket in this account, runs in GitHub Actions through
   OIDC, a read-only plan role and an approval-gated apply role (`terraform/README.md`).
   Foundation state is rebuilt by importing from AWS, not copied from HCP.
4. The Snyk token parameter is taken out of Terraform, so its value no longer lands in state.

## Still to do

- Rotate the Snyk token (it may have been in HCP-held state after a refresh).
- When HCP is reachable: revoke the personal HCP API token and the `TF_API_TOKEN` GitHub secret,
  delete the `hcp-runs` environment, and delete both HCP workspaces.
- Delete `jerney-hcp-terraform` once the new workflow has run an apply.

## Lessons

- OIDC removed the stolen-key risk, but every trust relationship is still attack surface:
  inventory them (`aws iam list-roles`, filter on the provider in the trust policy).
- The most dangerous finding was a dormant, over-privileged role from an older setup, not the
  role in active use.
- CloudTrail answers "was it used?" in minutes; check that before deciding how hard to react.
- Keep a vendor-down path for the infrastructure pipeline.
