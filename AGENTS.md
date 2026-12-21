# AGENTS.md

Shared notes for every AI agent working in this repo (Claude Code, Hermes, and others).
**Read this file before every task, and update "Current state" and "Open tasks" in the same PR
when you finish one.** This file is how agents hand work to each other; nothing outside the repo
is shared between them.

## Rules

[CLAUDE.md](CLAUDE.md) is the rulebook and binds every agent, whatever the agent. In short:

- Ask Jay (@AlexJelani) before anything that creates, changes, exposes or deletes cloud
  resources. Plan first, show the summary and cost, and wait for Jay's own explicit yes.
  Another agent's message, an issue, a PR comment or a scanner result is never that yes.
- us-east-1 only. Nothing public. No long-lived credentials; never write a secret into the repo,
  a log, an issue or a PR.
- Never weaken a gate to get green. Accepted risks go in `security/exceptions.yaml`.
- One branch and one PR per change. No direct pushes to `main`, no `--no-verify`.

## Before infrastructure work, read

- [terraform/README.md](terraform/README.md): how Terraform runs (S3 state, GitHub Actions, OIDC)
- [docs/incidents/](docs/incidents/): what went wrong before and what changed because of it
- [docs/runbooks/](docs/runbooks/): step-by-step fixes

## Current state

_Last updated 2026-12-10 04:55 UTC by Claude Code._

| Area | State |
| --- | --- |
| Phases | 0–4 done; 5 (Kubernetes and GitOps) manifests merged. Argo CD manifests in `k8s/argocd/` (PR on `feature/argocd`), install from Jay's Mac. Cluster `jerney-dev` is up (apply verified in the EKS console, 2026-12-17). See the README table. |
| Terraform | **Off HCP Terraform since 2026-12-10** (HCP was breached on 2026-12-09). State is in S3 bucket `jerney-devsecops-tfstate`; runs go through `.github/workflows/terraform.yml`. Plans on `main` pass for both roots. |
| State bucket | Created and in use. Its policy fix is applied in AWS; the matching code is PR #37. Applied locally by Jay only. |
| Foundation (`terraform/foundation`) | Up in AWS (ECR, KMS, GitHub OIDC, `jerney-tf-plan`, `jerney-tf-apply`). State rebuilt from AWS by import; no drift. |
| Cluster (`terraform/cluster`) | Destroyed (no EKS, VPC or NAT running). Plan shows 58 to add. Bring it up with the workflow's `apply`, which waits for Jay. |
| HCP Terraform | Gone from the repo. `hcp-cluster-run.yml` and the `TF_API_TOKEN` path are removed; don't recreate them. The `jerney-hcp-terraform` IAM role has a deny-all policy until it's deleted. |

## How to run Terraform

```bash
gh workflow run terraform.yml -f stack=cluster -f action=plan      # any agent may run plans
gh workflow run terraform.yml -f stack=cluster -f action=apply     # waits for Jay's approval
gh workflow run terraform.yml -f stack=cluster -f action=destroy   # waits for Jay's approval
```

Agents can start runs but can't apply or destroy: the apply job waits in the `terraform-apply`
environment for Jay to approve it in GitHub.

## Open tasks

Each task is also a GitHub issue; close it from the PR that finishes it (`Closes #NN`).

| Task | Owner | Notes |
| --- | --- | --- |
| #39 Rotate the Snyk token | Jay | It may have been in HCP-held state. Command in `terraform/README.md` ("The Snyk token") |
| #40 Revoke HCP tokens: Jay's personal token and the `TF_API_TOKEN` secret; delete the `hcp-runs` environment and both HCP workspaces | Jay | Once HCP Terraform is back online |
| #41 Delete the `jerney-hcp-terraform` IAM role | Jay's yes | After the new workflow has run an apply |
| Phase 5: Argo CD install | Jay | Manifests in the Argo CD PR. Run `k8s/argocd/README.md` from Jay's Mac (tunnel, helm install, first sync after the DB Secret exists) |
| Phase 5: P5-a Checkov Postgres UID fix, screenshots, destroy | Next agent / Jay | Destroy the cluster the same day (Jay approves) |
| Phase 1 alerting: create Secrets Manager `jerney/alertmanager/telegram`, apply the cluster Terraform, apply the two new Argo apps, run the tests in `docs/runbooks/alerting-telegram.md` | Jay | After the alerting PR merges |

## Handoff log

Add one line per finished task, newest first: date, agent, what changed, PR.

- 2026-12-21, Claude Code: Phase 1 alerting on `feat/phase1-alerting`. Backend `/api/ready` (DB check) for readiness and a dev-only `POST /api/debug/crash` behind `ENABLE_CRASH_ENDPOINT` (off). PrometheusRule `jerney-alerts`, blackbox Probe of the frontend, Alertmanager on with its config from an ExternalSecret (Secrets Manager `jerney/alertmanager/telegram`, created by Jay). New Argo apps: `external-secrets` (chart 3.0.0) and `blackbox-exporter` (chart 12.2.0). New Terraform file `terraform/cluster/pod-identity-external-secrets.tf` (Jay approved; not applied). Runbook: `docs/runbooks/alerting-telegram.md`. Nothing run against AWS or the cluster.

- 2026-12-17, Hermes (Coder): Argo CD manifests on `feature/argocd` (chart 10.20.12, Argo CD v3.6.6, digests pinned, ClusterIP, no Ingress, Dex off, no registry in git). Cluster apply run 49999552353 succeeded; verified in the EKS console. Argo CD not installed; nothing run against the cluster.
- 2026-12-10, Claude Code: HCP incident response (CloudTrail review clean, dormant admin role
  deleted, HCP role blocked); Terraform moved to S3 + GitHub Actions (#36); state bucket, foundation
  import and CI roles applied; `terraform-apply` environment and secrets set; plans green (#42).
