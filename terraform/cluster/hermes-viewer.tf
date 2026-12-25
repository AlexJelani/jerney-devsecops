# View-only cluster login for the Hermes agent, so Jay can ask it about the cluster from Telegram.
# Hermes looks and explains; it can't change anything.
#
# What it gets: the built-in "view" role (pods, logs, events, workloads, ConfigMaps) plus nodes,
# volumes and Argo CD apps. "view" leaves out Secrets, exec and port-forward, and so does this.
#
# No token is stored: scripts/hermes-login.sh issues one that expires, from Jay's Mac.
# Gated by var.bootstrap_k8s like the rest of the in-cluster resources (argocd.tf).

locals {
  # The Hermes server's address is kept out of this public repo: it comes from the GitHub Actions
  # variable HERMES_API_CIDR. Unset or empty means Hermes can't reach the cluster API.
  hermes_api_cidrs = compact([var.hermes_api_cidr])
}

resource "kubernetes_namespace_v1" "hermes" {
  count = var.bootstrap_k8s ? 1 : 0

  metadata {
    name = "hermes"
    labels = {
      "app.kubernetes.io/part-of"          = "hermes"
      "pod-security.kubernetes.io/enforce" = "restricted"
    }
  }
}

resource "kubernetes_service_account_v1" "hermes_viewer" {
  count = var.bootstrap_k8s ? 1 : 0

  metadata {
    name      = "hermes-viewer"
    namespace = kubernetes_namespace_v1.hermes[0].metadata[0].name
  }

  automount_service_account_token = false
}

resource "kubernetes_cluster_role_binding_v1" "hermes_view" {
  count = var.bootstrap_k8s ? 1 : 0

  metadata {
    name = "hermes-viewer-view"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "view"
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.hermes_viewer[0].metadata[0].name
    namespace = kubernetes_namespace_v1.hermes[0].metadata[0].name
  }
}

# Read-only on the cluster-wide things "view" doesn't cover. Never add secrets, nodes/proxy,
# pods/exec, or any verb other than get, list and watch.
resource "kubernetes_cluster_role_v1" "hermes_extra" {
  count = var.bootstrap_k8s ? 1 : 0

  metadata {
    name = "hermes-viewer-extra"
  }

  rule {
    api_groups = [""]
    resources  = ["nodes", "persistentvolumes"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = ["argoproj.io"]
    resources  = ["applications"]
    verbs      = ["get", "list", "watch"]
  }

  rule {
    api_groups = ["karpenter.sh"]
    resources  = ["nodepools", "nodeclaims"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_cluster_role_binding_v1" "hermes_extra" {
  count = var.bootstrap_k8s ? 1 : 0

  metadata {
    name = "hermes-viewer-extra"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role_v1.hermes_extra[0].metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.hermes_viewer[0].metadata[0].name
    namespace = kubernetes_namespace_v1.hermes[0].metadata[0].name
  }
}
