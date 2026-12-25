#!/usr/bin/env bash
# Prints a kubeconfig for the view-only Hermes account, with a token that expires (settings.env).
# Run it with admin kubectl access and send the output straight to the Hermes server, never to a file
# in this repo, a log or a chat. See docs/runbooks/hermes-readonly.md.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=scripts/hermes/settings.env
source ./settings.env

if [ -t 1 ]; then
  echo "Refusing to print a token to the terminal. Pipe the output to the Hermes server." >&2
  exit 1
fi

current=$(kubectl config current-context)
case "$current" in
  *"$CLUSTER_NAME") ;;
  *) echo "kubectl points at '$current', not $CLUSTER_NAME" >&2; exit 1 ;;
esac

server=$(kubectl config view --raw --minify --flatten -o jsonpath='{.clusters[0].cluster.server}')
ca=$(kubectl config view --raw --minify --flatten -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')
token=$(kubectl -n "$ACCESS_NAMESPACE" create token "$ACCESS_ACCOUNT" --duration="$TOKEN_DURATION")

cat <<EOF
apiVersion: v1
kind: Config
current-context: $CLUSTER_NAME-readonly
clusters:
  - name: $CLUSTER_NAME
    cluster:
      server: $server
      certificate-authority-data: $ca
contexts:
  - name: $CLUSTER_NAME-readonly
    context:
      cluster: $CLUSTER_NAME
      user: $ACCESS_ACCOUNT
users:
  - name: $ACCESS_ACCOUNT
    user:
      token: $token
EOF
