# Argo CD (Phase 5)

GitOps delivery for the `jerney` app. Argo CD runs in the `argocd` namespace of the EKS cluster and syncs
`k8s/` from `main`. Nothing is exposed publicly: the UI and API are reached with `kubectl port-forward`.

Pinned versions: chart `argo/argo-cd` **10.20.12** (Argo CD **v3.6.6**), Redis `8.6.4-alpine`, all images
pinned by digest in `values.yaml`. Dex (SSO) is off.

Placeholders below: `<BASTION_INSTANCE_ID>` and `<CLUSTER_ENDPOINT_HOST>` come from
`terraform output` in `terraform/cluster` (or the apply job log). `<ACCOUNT_ID>` is your AWS account
ID. Do not commit either value.

## 1. Open the tunnel (own terminal tab, keep it open)

```bash
aws ssm start-session --profile dev --target <BASTION_INSTANCE_ID> \
  --document-name AWS-StartPortForwardingSessionToRemoteHost \
  --parameters '{"host":["<CLUSTER_ENDPOINT_HOST>"],"portNumber":["443"],"localPortNumber":["8443"]}'
```

## 2. Kubeconfig

```bash
aws eks update-kubeconfig --name jerney-dev --region us-east-1 --profile dev
kubectl config set-cluster "$(kubectl config current-context)" \
  --server=https://127.0.0.1:8443 --tls-server-name=<CLUSTER_ENDPOINT_HOST>
kubectl get nodes
```

## 3. Install Argo CD

```bash
helm repo add argo https://argoproj.github.io/argo-helm && helm repo update argo
kubectl create namespace argocd
helm install argocd argo/argo-cd --version 10.20.12 --namespace argocd \
  -f k8s/argocd/values.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=5m
```

## 4. Register the app (no sync yet)

```bash
kubectl apply -f k8s/argocd/application.yaml
```

Set the registry override on the cluster. Keep the file outside the repo.

```bash
kubectl -n argocd patch application jerney --type merge -p '{
  "spec": {"source": {"kustomize": {"images": [
    "ghcr.io/alexjelani/jerney-backend=<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/jerney/backend:<TAG>",
    "ghcr.io/alexjelani/jerney-frontend=<ACCOUNT_ID>.dkr.ecr.us-east-1.amazonaws.com/jerney/frontend:<TAG>"
  ]}}}}'
```

`<TAG>` is the commit SHA in `k8s/kustomization.yaml` (`newTag`). The tag must be included: an
override without it resets the image to `:dev`, which doesn't exist in ECR, and pods fail with
`ImagePullBackOff`.

## 5. Create the DB Secret, then sync

The Secret is never in git (see `k8s/README.md`, step 2). Create it before the first sync:

```bash
kubectl create namespace jerney --dry-run=client -o yaml | kubectl apply -f -
kubectl -n jerney create secret generic jerney-db-credentials \
  --from-literal=DB_PASSWORD="$(openssl rand -hex 24)"
kubectl -n argocd patch application jerney --type merge -p '{"operation":{"sync":{}}}'
```

## 5b. Monitoring and alerting apps

These are synced from git like the jerney app. Apply them in any order:

```bash
kubectl apply -f k8s/argocd/external-secrets-application.yaml
kubectl apply -f k8s/argocd/monitoring-application.yaml
kubectl apply -f k8s/argocd/blackbox-exporter-application.yaml
kubectl apply -f k8s/argocd/monitoring-extras-application.yaml
```

Telegram alerting needs the Secrets Manager entry `jerney/alertmanager/telegram`, created once by
hand. See [docs/runbooks/alerting-telegram.md](../../docs/runbooks/alerting-telegram.md).

## 6. Verify

```bash
kubectl -n argocd get pods                                  # all Running
kubectl -n argocd get application jerney                    # Synced / Healthy
kubectl -n jerney get pods                                  # backend, frontend, postgres Running
kubectl get svc -A | grep -i LoadBalancer || echo "no LoadBalancer services"
```

Open the Argo CD UI. The initial admin password is in the `argocd-initial-admin-secret` Secret.
Change it, then delete the Secret:

```bash
kubectl -n argocd port-forward svc/argocd-server 8080:443   # https://localhost:8080
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

Open the app: `kubectl -n jerney port-forward svc/jerney-frontend 8080:80`.

## Teardown

The cluster is destroyed at the end of the session (Actions → Terraform → `cluster`, `destroy`, with
Jay's approval). Argo CD goes with it.
