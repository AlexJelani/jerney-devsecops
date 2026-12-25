# Runbook: Phase 7 live check

Confirms on a running cluster that metrics, the SLO dashboard, logs and Telegram alerts work. It is the last
item of [#126](https://github.com/AlexJelani/jerney-devsecops/issues/126). The cluster costs money while it
is up, so bringing it up and destroying it both need Jay's approval.

## 1. Bring it up

1. Run the cluster `apply` from the `terraform` workflow (see [terraform/README.md](../../terraform/README.md)).
2. Install Argo CD and its apps: `bootstrap_k8s=true`, from the owner's address (`terraform/cluster/argocd.tf`).
   Plan first and read the summary.
3. Register the jerney app and create its DB Secret: steps 4 and 5 of
   [k8s/argocd/README.md](../../k8s/argocd/README.md).

`kubectl -n argocd get applications` should show every app Synced and Healthy.

## 2. Backend metrics and the SLO dashboard

```bash
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090 &
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80 &
kubectl -n monitoring get secret -l app.kubernetes.io/name=grafana   # admin login; don't print it in a log
```

- <http://localhost:9090/targets>: `serviceMonitor/monitoring/jerney-backend` has 2 targets UP, and
  `probe/monitoring/jerney-app` is UP.
- <http://localhost:9090/rules>: the `jerney-slo` group has no errors.
- Grafana, dashboard **Jerney SLOs**: availability near 100%. Request success and latency say "No traffic" until
  the app is used, so open it and create a post.

## 3. Network rules and DNS

EKS Auto Mode enforces NetworkPolicies only when the `amazon-vpc-cni` ConfigMap turns them on
([AWS docs](https://docs.aws.amazon.com/eks/latest/userguide/auto-net-pol.html)). The bootstrap in step 1 creates it.
This is the first time the rules run on EKS, so test DNS first: if it is blocked, the backend can't find Postgres.

```bash
kubectl -n kube-system get configmap amazon-vpc-cni -o jsonpath='{.data}'; echo    # controller "true"
aws eks describe-cluster --name jerney-dev --region us-east-1 --profile dev \
  --query cluster.kubernetesNetworkConfig.serviceIpv4Cidr --output text             # 172.20.0.0/16

# Allowed: DNS, then frontend -> backend
kubectl -n jerney exec deploy/jerney-backend -- node -e "require('dns').promises.lookup('jerney-db').then(r=>console.log('DNS ok',r.address))"
kubectl -n jerney exec deploy/jerney-frontend -- nc -z -w 3 jerney-backend 5000 && echo "ok" || echo "BROKEN"

# Blocked: frontend -> metrics port, frontend -> database
kubectl -n jerney exec deploy/jerney-frontend -- nc -z -w 3 jerney-backend 9464 && echo "NOT ENFORCED" || echo "blocked"
kubectl -n jerney exec deploy/jerney-frontend -- nc -z -w 3 jerney-db 5432 && echo "NOT ENFORCED" || echo "blocked"
```

"blocked" only counts if DNS and port 5000 work; with broken DNS everything looks blocked.

- **DNS fails:** the service range must be `172.20.0.0/16`, because `allow-dns-egress` allows only `172.20.0.10`.
- **NOT ENFORCED:** check the ConfigMap, then restart the pods: `kubectl -n jerney rollout restart deploy`.
- **To back out:** set `enable-network-policy-controller` to `"false"` in the ConfigMap. This stops enforcement for
  the whole cluster, so ask Jay first, and fix it in Git afterwards.

## 4. Logs in CloudWatch

```bash
aws logs tail /jerney/jerney-dev/containers --since 10m --region us-east-1 --profile dev | head
```

Lines from the `jerney` namespace should be there.

## 5. Telegram

Follow "Test each alert" in [alerting-telegram.md](alerting-telegram.md): the Telegram path test first, then
"Backend down". The second one should also drop the availability SLO on the dashboard.

## 6. Finish

Tick the last box in #126, then destroy the cluster in this order. Every step needs Jay's yes. The first two run
from the owner's address: GitHub can't reach the cluster API, so its `destroy` is expected to fail while Terraform
still tracks Argo CD in the cluster.

1. Delete the app and the Postgres volume, so no EBS disk is left behind and billed:

   ```bash
   kubectl -n argocd patch application jerney --type merge -p '{"spec":{"syncPolicy":null}}'
   kubectl -n jerney delete statefulset jerney-db
   kubectl -n jerney delete pvc --all
   kubectl get pv     # wait until no jerney volume is listed
   ```

2. Remove what the bootstrap added. In `terraform/cluster`, plan with `bootstrap_k8s=false`. Expect 0 to add,
   0 to change, 3 to destroy (`argocd`, `argocd-apps` and the `amazon-vpc-cni` ConfigMap). Then apply that plan.
3. Run the cluster `destroy` from the workflow, and approve it.
4. Check nothing is left: `aws ec2 describe-volumes --region us-east-1 --profile dev --filters Name=status,Values=available --query 'Volumes[].VolumeId'`.
