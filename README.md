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
| 3 | Multi-stage, non-root Dockerfiles; Docker Compose | Planned |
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

## Run locally (without containers)

```bash
# PostgreSQL 16 running locally with a database and user for the app
cd backend && npm install && cp .env.example .env && npm start   # API on :5000
cd frontend && npm install && npm run dev                         # UI on :5173
```

## Known security findings to fix in later phases

- `deploy/setup.sh` hardcodes a database password (secret scanning will flag it; it moves to a secret store).

## How this repo is built

Work is done with Claude Code as an AI pair: each phase lands as a reviewed pull request, and every change
passes the same lint and security gates as hand-written code before merge.
