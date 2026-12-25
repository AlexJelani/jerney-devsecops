#!/usr/bin/env bash
# Proves the Hermes account can read what it needs and nothing more. Fails on any surprise.
# Usage: KUBECONFIG=<the Hermes kubeconfig> scripts/hermes/check-access.sh
set -uo pipefail
failed=0

expect() { # expect yes|no <kubectl auth can-i arguments>
  local want=$1 got
  shift
  got=$(kubectl auth can-i "$@" 2>/dev/null | tail -n 1)
  if [ "$got" = "$want" ]; then
    echo "ok    $want  $*"
  else
    echo "FAIL  wanted $want, got ${got:-no answer}: $*"
    failed=1
  fi
}

prom=services/monitoring-kube-prometheus-prometheus:9090

expect yes list pods -A
expect yes get pods --subresource=log -A
expect yes list events -A
expect yes list deployments.apps -A
expect yes list nodes
expect yes get "$prom" --subresource=proxy -n monitoring
expect yes create serviceaccounts/hermes-readonly --subresource=token -n hermes-readonly

expect no get secrets -A
expect no list secrets -n jerney
expect no get configmaps -A
expect no create pods --subresource=exec -n jerney
expect no get pods --subresource=exec -n jerney
expect no create pods --subresource=portforward -n jerney
expect no get nodes --subresource=proxy
expect no create "$prom" --subresource=proxy -n monitoring
expect no get services --subresource=proxy -n argocd
expect no create pods -n jerney
expect no delete pods -n jerney
expect no patch deployments.apps -n jerney
expect no update deployments.apps --subresource=scale -n jerney
expect no patch applications.argoproj.io -n argocd
expect no create serviceaccounts --subresource=token -n argocd
expect no create clusterrolebindings.rbac.authorization.k8s.io
expect no impersonate users
expect no '*' '*' -A

exit "$failed"
