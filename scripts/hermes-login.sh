#!/usr/bin/env bash
# Give the Hermes server a view-only login to jerney-dev that expires (12 hours by default).
# Run it on Jay's Mac. The token goes straight to the server over SSH: it is never printed and
# never saved on the Mac. What it can see: terraform/cluster/hermes-viewer.tf.
#
#   scripts/hermes-login.sh            # 12 hours
#   scripts/hermes-login.sh 2h         # shorter (EKS allows 24h at most)
#   scripts/hermes-login.sh --remove   # delete the login file from the server
#
# --remove deletes the file only. To cancel a token at once, delete the ServiceAccount
# (kubectl -n hermes delete serviceaccount hermes-viewer), then apply Terraform and log in again.
set -euo pipefail

HOST="${HERMES_HOST:-hermes-oci}"
PROFILE="${AWS_PROFILE:-dev}"
REGION="us-east-1"
CLUSTER="jerney-dev"
REMOTE=".kube/jerney-viewer"

if [ "${1:-}" = "--remove" ]; then
  ssh "$HOST" "rm -f ~/$REMOTE"
  echo "Removed the Hermes login from $HOST."
  exit 0
fi

DURATION="${1:-12h}"
case "$DURATION" in
  *[!0-9hm]* | "") echo "usage: $0 [duration such as 12h or 30m | --remove]" >&2; exit 2 ;;
esac

# An own kubeconfig, so this never depends on (or changes) the Mac's current context.
ADMIN="$(mktemp)"
trap 'rm -f "$ADMIN"' EXIT
aws eks update-kubeconfig --kubeconfig "$ADMIN" --name "$CLUSTER" --region "$REGION" --profile "$PROFILE" >/dev/null
kc() { kubectl --kubeconfig "$ADMIN" "$@"; }

SERVER="$(kc config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
CA="$(kc config view --minify --raw -o jsonpath='{.clusters[0].cluster.certificate-authority-data}')"
TOKEN="$(kc -n hermes create token hermes-viewer --duration="$DURATION")"

ssh "$HOST" "umask 077; mkdir -p ~/.kube; cat > ~/$REMOTE.new && mv ~/$REMOTE.new ~/$REMOTE" <<EOF
apiVersion: v1
kind: Config
current-context: $CLUSTER-viewer
clusters:
  - name: $CLUSTER
    cluster:
      server: $SERVER
      certificate-authority-data: $CA
users:
  - name: hermes-viewer
    user:
      token: $TOKEN
contexts:
  - name: $CLUSTER-viewer
    context:
      cluster: $CLUSTER
      user: hermes-viewer
      namespace: jerney
EOF
unset TOKEN

# Prove it from the server: it can read pods, and it can't read Secrets or change anything.
ssh "$HOST" "REMOTE=$REMOTE bash -s" <<'EOF'
set -u
k() { kubectl --kubeconfig "$HOME/$REMOTE" --request-timeout=15s "$@"; }
fail() { echo "FAILED: $1" >&2; exit 1; }
k get pods -n jerney >/dev/null 2>&1 || fail "Hermes can't read the cluster. Is its address in HERMES_API_CIDR, and applied?"
denied() {
  # can-i exits 1 for "no", so compare the answer itself.
  answer="$(k auth can-i "$@" 2>/dev/null)" || true
  [ "$answer" = "no" ] || { rm -f "$HOME/$REMOTE"; fail "expected 'no' for: $* (login removed)"; }
}
denied get secrets -A
denied create pods/exec -A
denied delete pods -A
denied patch deployments.apps -A
denied create serviceaccounts/token -A
echo "OK: Hermes can read the cluster, and can't read Secrets or change anything."
EOF
echo "This login expires in $DURATION."
