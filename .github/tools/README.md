Hash-locked tool pins used by `.github/workflows/shift-left-ci.yml`.

- `semgrep.txt`, `checkov.txt`: regenerate with `pip-compile --generate-hashes --allow-unsafe --strip-extras -o <tool>.txt <tool>.in` (Python 3.12).
- `snyk/`: Snyk CLI pinned in `package.json`; `package-lock.json` holds its integrity hash.
