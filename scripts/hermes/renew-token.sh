#!/usr/bin/env bash
# Runs on the Hermes server from a timer. Uses the current token to get a new one before it expires.
# If the server is off for longer than the token lasts, run make-kubeconfig.sh again from the Mac.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=scripts/hermes/settings.env
source ./settings.env

config="${HERMES_KUBECONFIG:-$HOME/.kube/$CLUSTER_NAME-readonly}"
umask 077
new=$(mktemp "$config.XXXXXX")
trap 'rm -f "$new"' EXIT

token=$(kubectl --kubeconfig "$config" -n "$ACCESS_NAMESPACE" create token "$ACCESS_ACCOUNT" --duration="$TOKEN_DURATION")
# The token goes through the environment and a pipe, not a command argument, so `ps` can't show it.
TOKEN="$token" awk '/^      token: /{print "      token: " ENVIRON["TOKEN"]; next} {print}' "$config" > "$new"
kubectl --kubeconfig "$new" -n "$ACCESS_NAMESPACE" auth can-i list pods --quiet
mv "$new" "$config"
echo "Token renewed for $TOKEN_DURATION."
