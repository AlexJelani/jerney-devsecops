# Runbook: Phase 1 alerting (Alertmanager to Telegram)

What it is: Prometheus rules for the jerney app (`k8s-monitoring/alerts-jerney.yaml`), a blackbox
check of the frontend from inside the cluster (`k8s-monitoring/probe-frontend.yaml`), and
Alertmanager routing to Telegram. The bot token and chat ID live only in AWS Secrets Manager; External
Secrets Operator (ESO) copies them into the Secret `monitoring/alertmanager-telegram` through EKS Pod
Identity. Nothing secret is in git.

| Alert | Fires when | Severity |
| --- | --- | --- |
| `JerneyBackendDown` | backend Deployment has 0 available pods for 2m | critical |
| `JerneyBackendPodNotReady` | a backend pod fails readiness (`/api/ready`, checks the DB) for 5m | warning |
| `JerneyBackendCrashLooping` | backend container restarts 3+ times in 10m, or is in CrashLoopBackOff | critical |
| `JerneyAppUnreachable` | GET `/api/ready` through the frontend, backend Service and database fails for 2m, and neither `JerneyBackendDown` nor `JerneyFrontendProbeFailed` explains it | critical |
| `JerneyFrontendProbeFailed` | blackbox GET of `jerney-frontend/healthz` fails for 2m | critical |
| `JerneyFrontendProbeMissing` | no probe results for 10m (blackbox exporter or Probe broken) | warning |

Only alerts labelled `notify: telegram` go to Telegram. The chart's default rules (Watchdog and so
on) still show in the Alertmanager UI but go to a `null` receiver.

## One-time setup (by hand, outside the cluster)

1. **Telegram bot.** Use an existing bot or create one with @BotFather (`/newbot`). Send the bot a
   message, then find your chat ID (for example from `https://api.telegram.org/bot<token>/getUpdates`
   in your own browser, or @userinfobot). For a group, the chat ID is negative (`-100...`).
2. **Secrets Manager entry** in us-east-1, named exactly `jerney/alertmanager/telegram`, JSON with
   keys `bot_token` and `chat_id`. About $0.40/month. Create it without echoing the token:

   ```bash
   read -rs TOKEN     # paste the bot token, then Enter (not echoed)
   read -r CHAT_ID    # your chat ID
   aws secretsmanager create-secret --region us-east-1 --profile <your-sso-profile> \
     --name jerney/alertmanager/telegram \
     --secret-string "$(jq -cn --arg t "$TOKEN" --arg c "$CHAT_ID" '{bot_token:$t,chat_id:$c}')"
   unset TOKEN CHAT_ID
   ```

   To change it later: `aws secretsmanager put-secret-value` with the same `--secret-string`. ESO
   picks it up within an hour (`refreshInterval: 1h`), or at once with the force-sync command below.
3. **Terraform.** `terraform/cluster/pod-identity-external-secrets.tf` adds the ESO role (read-only on
   that one secret) and its Pod Identity association. Run the cluster plan/apply through the
   workflow as usual. It is rebuilt with the cluster.

## Each session (after the cluster and Argo CD are up)

Apply the Argo apps along with the ones you already apply:

```bash
kubectl apply -f k8s/argocd/external-secrets-application.yaml
kubectl apply -f k8s/argocd/blackbox-exporter-application.yaml
kubectl apply -f k8s/argocd/monitoring-application.yaml
kubectl apply -f k8s/argocd/monitoring-extras-application.yaml
```

`monitoring-extras` retries until the ESO and Prometheus CRDs exist, so the order does not matter.

## Check it

```bash
kubectl -n argocd get applications                                  # all Synced / Healthy
kubectl get clustersecretstore aws-secrets-manager                  # Ready=True
kubectl -n monitoring get externalsecret alertmanager-telegram      # SecretSynced
kubectl -n monitoring get secret alertmanager-telegram              # exists (don't print it)
kubectl -n monitoring get pods | grep -E 'alertmanager|blackbox'    # Running
kubectl -n monitoring get prometheusrule jerney-alerts
kubectl -n monitoring get probe jerney-frontend
```

Force a resync after changing the secret:

```bash
kubectl -n monitoring annotate externalsecret alertmanager-telegram force-sync="$(date +%s)" --overwrite
```

Prometheus and Alertmanager UIs (port-forward only):

```bash
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090 &
kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093 &
# http://localhost:9090/alerts  -> the jerney-backend and jerney-frontend groups
# http://localhost:9090/targets -> probe/monitoring/jerney-frontend is UP
# http://localhost:9093          -> Alertmanager, with active alerts and silences
```

If the service names differ, list them with `kubectl -n monitoring get svc`.

## Test each alert

**Telegram path only** (sends one test message, nothing breaks):

```bash
curl -s -XPOST localhost:9093/api/v2/alerts -H 'Content-Type: application/json' \
  -d '[{"labels":{"alertname":"TelegramTest","notify":"telegram","severity":"info"},
        "annotations":{"summary":"Test from the runbook"}}]'
```

The tests below change the cluster by hand, which Argo CD's selfHeal would undo at once. Turn
selfHeal off for the jerney app first, and put it back afterwards.

selfHeal off isn't enough if Argo CD still has a newer commit to deploy: it will sync that commit and undo the test
([incident 1](../incidents/2026-12-25-backend-scaled-to-zero.md)). First check that the last synced commit is the latest
`main`, sync the app if it isn't, and don't merge anything during the test. Log in to Grafana now too, not during the outage:

```bash
git fetch -q origin main && git rev-parse origin/main
kubectl -n argocd get application jerney -o jsonpath='{.status.operationState.syncResult.revision}{"\n"}'
```

Then:

```bash
kubectl -n argocd patch application jerney --type merge \
  -p '{"spec":{"syncPolicy":{"automated":{"selfHeal":false}}}}'
# ... run a test ...
kubectl apply -f k8s/argocd/application.yaml   # selfHeal back on; Argo reverts the test change
```

After `kubectl apply`, re-run the registry override from `k8s/argocd/README.md` step 4 if the
apply removed it.

**Crash loop** (`JerneyBackendCrashLooping`, within about 5 minutes):

```bash
kubectl -n jerney set env deploy/jerney-backend ENABLE_CRASH_ENDPOINT=true
kubectl -n jerney rollout status deploy/jerney-backend
POD=$(kubectl -n jerney get pod -l app=jerney-backend -o name | head -1)
for i in 1 2 3 4; do
  kubectl -n jerney wait --for=condition=Ready "$POD" --timeout=180s
  kubectl -n jerney exec "$POD" -c backend -- \
    node -e "fetch('http://127.0.0.1:5000/api/debug/crash',{method:'POST'}).then(r=>console.log(r.status))"
  sleep 5
done
kubectl -n jerney get "$POD"     # RESTARTS 3+, maybe CrashLoopBackOff
```

**Backend down** (`JerneyBackendDown` after 2m):

```bash
kubectl -n jerney scale deploy/jerney-backend --replicas=0
```

**Backend not ready** (readiness fails because the DB is gone; with every pod unready,
`JerneyBackendDown` fires and hides the per-pod alert):

```bash
kubectl -n jerney scale statefulset/jerney-db --replicas=0
```

**App unreachable, pods healthy** (`JerneyAppUnreachable` after 2m; the Service points at no pods):

```bash
kubectl -n jerney patch service jerney-backend -p '{"spec":{"selector":{"app":"jerney-backend-v2"}}}'
```

**Frontend probe** (`JerneyFrontendProbeFailed` after 2m):

```bash
kubectl -n jerney scale deploy/jerney-frontend --replicas=0
```

Restore with `kubectl apply -f k8s/argocd/application.yaml` (selfHeal back on). You should get a
"RESOLVED" message in Telegram for each alert.

## Troubleshooting

- **ExternalSecret `SecretSyncedError`**: run `kubectl -n monitoring describe externalsecret alertmanager-telegram`.
  `AccessDenied` means the Pod Identity association is missing (Terraform not applied) or the secret
  name doesn't match `jerney/alertmanager/telegram`. Restart ESO after applying Terraform:
  `kubectl -n external-secrets rollout restart deploy/external-secrets`.
- **Alertmanager has no Telegram receiver**: the Secret is missing, so the operator runs a default
  config. Fix the ExternalSecret first.
- **Telegram 400 "chat not found"**: wrong `chat_id`, or you never messaged the bot.
- **Telegram 401**: wrong or revoked `bot_token`.
