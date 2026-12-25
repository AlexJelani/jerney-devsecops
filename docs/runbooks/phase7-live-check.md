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

## 3. Is the metrics port really Prometheus-only?

```bash
kubectl -n jerney exec deploy/jerney-frontend -- nc -z -w 3 jerney-backend 9464 && echo REACHED || echo blocked
```

It should say `blocked`. **Expect `REACHED` for now:** EKS Auto Mode ignores NetworkPolicies until its network
policy controller is turned on with the `amazon-vpc-cni` ConfigMap in `kube-system`
([AWS docs](https://docs.aws.amazon.com/eks/latest/userguide/auto-net-pol.html)), and this repo doesn't create
it. Check with `kubectl -n kube-system get configmap amazon-vpc-cni -o yaml`. Turn it on in its own pull request:
`allow-dns-egress` selects CoreDNS pods, and Auto Mode may not run CoreDNS as pods, so DNS has to be tested with it.

## 4. Logs in CloudWatch

```bash
aws logs tail /jerney/jerney-dev/containers --since 10m --region us-east-1 --profile dev | head
```

Lines from the `jerney` namespace should be there.

## 5. Telegram

Follow "Test each alert" in [alerting-telegram.md](alerting-telegram.md): the Telegram path test first, then
"Backend down". The second one should also drop the availability SLO on the dashboard.

## 6. Finish

Tick the last box in #126, then run the cluster `destroy` from the workflow.
