# Kubernetes manifests

Deploys the 3-tier app into the `jerney` namespace.

```bash
# 1. Namespace (enforces the "restricted" Pod Security Standard)
kubectl apply -f k8s/namespace.yaml

# 2. DB password: created out of band, never committed
kubectl -n jerney create secret generic jerney-db-credentials \
  --from-literal=DB_PASSWORD="$(openssl rand -hex 24)"

# 3. Everything else
kubectl apply -k k8s/

# 4. Open the app (no load balancer needed)
kubectl -n jerney port-forward svc/jerney-frontend 8080:80
```

| File | What it holds |
| --- | --- |
| `namespace.yaml` | Namespace with Pod Security Admission set to `restricted` |
| `network-policies.yaml` | Default deny for ingress and egress, then only frontend -> backend -> db and DNS |
| `db-config.yaml` | Non-secret DB settings (name, user) |
| `postgres.yaml` | Postgres StatefulSet with a 5 Gi PVC and headless Service |
| `backend.yaml`, `frontend.yaml` | Deployments (2 replicas, rolling updates) and Services |

Security settings on every pod: non-root UID, read-only root filesystem, all capabilities dropped,
no privilege escalation, `RuntimeDefault` seccomp, no service-account token, CPU and memory limits.
The DB password is mounted as a file (`DB_PASSWORD_FILE`, `POSTGRES_PASSWORD_FILE`), not passed as an
environment variable.

The `Kubernetes smoke test (kind)` workflow deploys these manifests to a throwaway cluster on every
pull request that touches them, runs an end-to-end request and checks that the frontend cannot reach
the database.

## Image tags and the registry

`kustomization.yaml` carries the image tags. On every push to `main`, the supply-chain workflow
pushes signed images to ECR and rewrites `newTag` to that commit's SHA. The ECR registry address is
deliberately not committed (it contains the AWS account ID, and this repo is public). At deploy time
Argo CD overrides the image names with a kustomize image override, for example
`ghcr.io/alexjelani/jerney-backend=<account>.dkr.ecr.us-east-1.amazonaws.com/jerney/backend`, set on
the Application from outside the repo (Phase 5). The kind smoke test pins the tags back to `:dev`
because it builds and loads the images locally.
