# Jerney DevSecOps

End-to-end DevSecOps on a 3-tier blog app (React + Vite + Nginx, Node.js + Express, PostgreSQL):
infrastructure as code, hardened containers, Kubernetes on AWS EKS, a security-first CI pipeline and GitOps delivery.

> The application code comes from [iam-veeramalla/Jerney](https://github.com/iam-veeramalla/Jerney) (`main` branch),
> used as the demo app for this project. All DevSecOps work in this repository (Docker, Kubernetes, Terraform,
> pipelines, security tooling) is built here, phase by phase. The original README is kept in
> [docs/upstream-README.md](docs/upstream-README.md).

## Roadmap

| Phase | Scope | Status |
| --- | --- | --- |
| 0 | Repository setup | Done |
| 3 | Multi-stage, non-root Dockerfiles; Docker Compose | Done |
| 4 | Kubernetes manifests, NetworkPolicies, pod security context | Planned |
| 5 | GitHub Actions: ESLint, npm audit (SCA), build and push to GHCR, Trivy, Checkov, Hadolint, manifest tag bump | Planned |
| 8 | SAST (Semgrep/CodeQL), DAST (OWASP ZAP), SBOM + Cosign signing, AI-assisted triage of scanner findings, LLM security tests | Planned |
| 2 | Terraform: VPC, EKS Auto Mode, IAM, KMS secrets encryption | Planned |
| 6 | Argo CD GitOps delivery to EKS | Planned |
| 7 | Teardown runbook and architecture write-up | Planned |

Phase 1 (manual EC2 deployment) is documented by the upstream project in `deploy/`.

## Architecture

```
Browser ──▶ Frontend (React, Nginx :80) ──▶ Backend (Express :5000) ──▶ PostgreSQL :5432
```

## Prerequisites

Local tooling used across the phases. Versions are the minimums this project is tested with.

| Tool | Minimum | Used for |
| --- | --- | --- |
| Git | any recent | Source control |
| Docker (Docker Desktop or OrbStack) | 24+ | Building and running the containers |
| Node.js / npm | 20+ | Frontend and backend builds, ESLint, `npm audit` |
| AWS CLI | v2 | EKS access and Terraform authentication |
| Terraform | 1.5+ (tfenv recommended) | Infrastructure as code (Phase 2) |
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
docker compose up --build
# open http://localhost:8080
```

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
| Health checks on every service; frontend port bound to localhost only | Dockerfiles, `docker-compose.yml` |

## Known security findings to fix in later phases

- `deploy/setup.sh` hardcodes a database password (secret scanning will flag it; it moves to a secret store).

## How this repo is built

Work is done with Claude Code as an AI pair: each phase lands as a reviewed pull request, and every change
passes the same lint and security gates as hand-written code before merge.
