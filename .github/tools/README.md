Pinned CI tools for `.github/workflows/shift-left-ci.yml`.

- Scanners (Gitleaks, Semgrep, Checkov, Hadolint, Trivy) run from official container images pinned by digest in the workflow's `env` block.
- `snyk/`: the Snyk CLI, pinned in `package.json` with its integrity hash in `package-lock.json`; installed with `npm ci`.

Dependabot updates both.
