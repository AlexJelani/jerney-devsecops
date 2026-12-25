# Jerney DevSecOps

End-to-end DevSecOps on a 3-tier blog app (React + Vite + Nginx, Node.js + Express, PostgreSQL):
infrastructure as code, hardened containers, Kubernetes on AWS EKS, a security-first CI pipeline and GitOps delivery.

> The application code comes from [iam-veeramalla/Jerney](https://github.com/iam-veeramalla/Jerney) (`main` branch),
> used as the demo app for this project. All DevSecOps work in this repository (Docker, Kubernetes, Terraform,
> pipelines, security tooling) is built here, phase by phase. The original README is kept in
> [docs/upstream-README.md](docs/upstream-README.md).

## Roadmap

Phases are listed in the order they are built. Phases 8 (AIOps agent) and 9 (AI security) were merged into one
Hermes SRE agent, which comes after Phase 10 so it can be tested on those six incidents.

| Phase | Goal | Status |
| --- | --- | --- |
| 0 | Repo and guardrails: pre-commit Gitleaks, CODEOWNERS, safe-mode rules for AI-assisted work | Done |
| 1 | Local stack: hardened multi-stage, non-root images and Docker Compose; Prometheus metrics and Grafana | Done |
| 2 | Shift-left CI: Gitleaks, ESLint, Semgrep, Snyk, npm audit, Dependabot, Hadolint, Checkov, Trivy, with failing gates ([workflow](.github/workflows/shift-left-ci.yml)) | Done |
| 3 | Infrastructure as code: Terraform with S3 state and GitHub Actions via OIDC (moved off HCP Terraform after its Dec 2026 incident), VPC, EKS Auto Mode in private subnets, KMS, least-privilege IAM ([terraform/](terraform/)) | Done |
| 4 | Supply chain: images pushed to ECR via GitHub OIDC, Syft SBOM, Cosign signing ([workflow](.github/workflows/supply-chain.yml)) | Done |
| 5 | Kubernetes and GitOps: restricted Pod Security, default-deny NetworkPolicies, Argo CD delivery | Done (Argo CD auto-sync on dev, selfHeal on, prune off; image tags are pinned by a cluster-side override, see k8s/argocd/README.md) |
| 6 | Admission control and DAST: Kyverno rejects non-compliant pods; OWASP ZAP on every PR | Done, with one open exception. Pod-security policy is enforced (60/60 pass). Image-signature policy is in Audit: ECR access now works through IRSA, but the signatures are stored as OCI referrers, which Kyverno does not read. Cosign verifies them. Follow-up: write signatures in legacy tag format, re-sign, then enforce. ZAP baseline runs on app and k8s PRs |
| 7 | Observability: Prometheus, Grafana, SLO dashboard, logs | In progress ([#126](https://github.com/AlexJelani/jerney-devsecops/issues/126)). Merged: kube-prometheus-stack, Argo CD and Kyverno dashboards, Telegram alerts, Fluent Bit to CloudWatch through IRSA. Backend scrape, SLO rules and dashboard, network rules and logs checked on a live cluster on 2026-12-25 ([runbook](docs/runbooks/phase7-live-check.md)). Remaining: confirm an alert arrived in Telegram |
| 10 | Break and fix: six incidents, each with detection, root cause, fix and a written postmortem | Planned ([#127](https://github.com/AlexJelani/jerney-devsecops/issues/127)) |
| Hermes SRE agent (replaces 8 and 9) | Read-only agent: reads metrics, logs and `kubectl get`/`describe`, then writes a diagnosis for a human to act on. Tested on the six incidents, with its accuracy recorded | Planned ([#128](https://github.com/AlexJelani/jerney-devsecops/issues/128)) |
| 11 | Teardown and write-up: AWS bill back to $0, architecture and lessons learned | Planned ([#129](https://github.com/AlexJelani/jerney-devsecops/issues/129)) |

No AWS keys are stored anywhere: CI and Terraform reach AWS through OIDC. Nothing is exposed on a public
load balancer; services are reached with `kubectl port-forward`. The upstream manual EC2 deployment script
is kept in `deploy/` for reference.

## Architecture

```
Browser ──▶ Frontend (React, Nginx :8080) ──▶ Backend (Express :5000) ──▶ PostgreSQL :5432
                                                 │ :9464 /metrics
                                                 ▼
                                            Prometheus :9090 ──▶ Grafana :3000
```

## Prerequisites

Local tooling used across the phases. Versions are the minimums this project is tested with.

| Tool | Minimum | Used for |
| --- | --- | --- |
| Git | any recent | Source control |
| Docker (Docker Desktop or OrbStack) | 24+ | Building and running the containers |
| Node.js / npm | 20+ | Frontend and backend builds, ESLint, `npm audit` |
| AWS CLI | v2 | EKS access and Terraform authentication |
| Terraform | 1.5+ (tfenv recommended) | Infrastructure as code (Phase 3) |
| kubectl, Helm | current | Kubernetes deployment (Phases 4 and 6) |
| kind | current | Local Kubernetes cluster for testing manifests |
| Python | 3.10+ | pre-commit and Python-based scanners |
| pre-commit | 3+ | Running the security hooks before each commit |
| Gitleaks | 8+ | Secret scanning |
| Trivy | current | Image and dependency vulnerability scanning |
| Hadolint | current | Dockerfile linting |
| Checkov | 3+ | IaC and Kubernetes misconfiguration scanning |
| Semgrep | current | Static analysis (SAST) |
| GitHub CLI (`gh`) | current | Pull requests and Actions from the terminal |

On macOS everything installs with Homebrew:

```bash
brew install git node awscli tfenv kubectl helm kind pre-commit gitleaks trivy hadolint checkov semgrep gh
```

Make sure `aws --version` reports `aws-cli/2.x`: an older v1 from another Python install (for example Anaconda)
earlier on your `PATH` will shadow it.

## Run locally with Docker Compose

```bash
cp .env.example .env        # then set DB_PASSWORD to a long random value
mkdir -p secrets && openssl rand -base64 24 > secrets/grafana_admin_password.txt
docker compose up --build
# app:        http://localhost:8080
# Grafana:    http://localhost:3000  (user admin, password in secrets/grafana_admin_password.txt)
# Prometheus: http://localhost:9090
```

`.env` and `secrets/` are git-ignored. The Grafana password is a Compose file secret, so it never enters
an environment variable and the app containers never see it.

## Metrics and dashboards

The backend exposes Prometheus metrics with [prom-client](https://github.com/siimon/prom-client) on a separate
port (`9464`, path `/metrics`). Prometheus scrapes it every 15 seconds and Grafana loads the **Jerney backend**
dashboard from Git (`monitoring/grafana/dashboards/`), so dashboards are reviewed like code.

| Metric | What it shows |
| --- | --- |
| `http_request_duration_seconds` (histogram) | Request rate, latency percentiles and errors by `method`, `route` and `status_code` |
| `jerney_db_pool_connections{state}` | PostgreSQL pool connections: total, idle, waiting |
| `process_*`, `nodejs_*` | CPU, memory, heap, event loop lag, garbage collection |

In the cluster, Prometheus Operator scrapes the same port (`k8s-monitoring/servicemonitors.yaml`), and the
**Jerney SLOs** dashboard tracks three targets over the last 24 hours, each with its error budget:

| SLO | Good | Target |
| --- | --- | --- |
| Availability | `/api/ready` answers 200 through Nginx, backend and database, checked every 30 seconds | 99% |
| Request success | API requests that did not end in a 5xx | 99% |
| Latency | API requests without a 5xx that took 250 ms or less | 95% |

Targets and formulas are in `k8s-monitoring/slo-jerney.yaml`.

Security choices:

- Routes are labelled by pattern (`/api/posts/:id`), never by raw URL, so ids and scanner probes cannot
  create unbounded time series. Unknown paths are counted as `unmatched`.
- `/metrics` is not on the API port, so Nginx (which proxies only `/api/`) never exposes it, and its port is
  not published to the host. Docker networks cannot filter by port, so containers that share a network with
  the backend can still reach it; in Kubernetes a NetworkPolicy allows it from Prometheus only (tested in kind on
  each PR, and on EKS in the [live check](docs/runbooks/phase7-live-check.md)).
- The scrape network (`monitoring`) is internal: no outbound internet. Prometheus and Grafana are published on
  `127.0.0.1` only.
- Prometheus uses the distroless image (no shell); both run as non-root with read-only root filesystems, all
  capabilities dropped and `no-new-privileges`. Images are pinned by tag and digest.
- Grafana: no anonymous access, no sign-up, no default `admin/admin`, Content-Security-Policy on, update checks
  and telemetry off, and provisioned dashboards cannot be edited from the UI.

## Local guardrails

A pre-commit hook runs [Gitleaks](https://github.com/gitleaks/gitleaks) and basic hygiene checks before every
commit, so a secret is blocked before it ever reaches Git history.

```bash
pip install pre-commit        # or: brew install pre-commit
pre-commit install
pre-commit run --all-files
```

Gitleaks uses its default rules plus the documented exceptions in [.gitleaks.toml](.gitleaks.toml).
[CLAUDE.md](CLAUDE.md) holds the safe-mode rules for AI-assisted work in this repo: plan before apply,
ask before creating or exposing AWS resources, no stored cloud keys, and never weakening a security gate.

## Terraform runs from GitHub

The `terraform` workflow plans every pull request that touches `terraform/` with a read-only role,
and applies only after Jay approves the `terraform-apply` environment. The cluster goes up and down
each session from Actions → Terraform → Run workflow (`cluster`, `apply` or `destroy`). Trigger a
plan from the CLI with:

```bash
gh workflow run terraform.yml -f stack=cluster -f action=plan
```

State lives in an S3 bucket in this AWS account and AWS access is GitHub OIDC only. Details, and
why the project left HCP Terraform after HashiCorp's December 2026 incident, are in
[terraform/README.md](terraform/README.md) and
[docs/incidents/2026-12-10-hcp-terraform.md](docs/incidents/2026-12-10-hcp-terraform.md).

## Container hardening

| Control | Where |
| --- | --- |
| Multi-stage builds; only production dependencies in the backend image | `backend/Dockerfile`, `frontend/Dockerfile` |
| Base images pinned to version tag and `sha256` digest (Node 24 LTS, nginx-unprivileged, Postgres 16) | Dockerfiles, `docker-compose.yml` |
| Non-root users by numeric UID (backend 1000, frontend 101, Postgres 70) | Dockerfiles, `docker-compose.yml` |
| Read-only root filesystem, all Linux capabilities dropped, `no-new-privileges` | `docker-compose.yml` |
| Database on an internal network the frontend cannot reach | `docker-compose.yml` |
| App files owned by root, so the runtime user cannot modify code | `backend/Dockerfile` |
| Security headers including a Content-Security-Policy; `server_tokens off` | `frontend/nginx.conf` |
| Health checks on every service; frontend, Prometheus and Grafana ports bound to localhost only | Dockerfiles, `docker-compose.yml` |

## Known security findings to fix in later phases

- `deploy/setup.sh` hardcodes a database password. Gitleaks default rules do not catch this SQL `PASSWORD '...'` form, so it is a reminder that secret scanning is a safety net, not a proof. It moves to a secret store in a later phase.

## How this repo is built

Work is done with Claude Code as an AI pair: each phase lands as a reviewed pull request, and every change
passes the same lint and security gates as hand-written code before merge.
