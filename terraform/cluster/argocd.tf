# Argo CD bootstrap and app set, managed by Terraform (no manual helm installs).
#
# Gated by var.bootstrap_k8s (default false). With it false, nothing here touches the cluster API,
# so the GitHub-hosted apply still works. The cluster API only accepts the owner's address
# (var.api_allowed_cidrs), so the bootstrap is run from that address:
#   terraform apply -var bootstrap_k8s=true
#
# Argo CD then syncs the apps in k8s/argocd/apps.yaml.tpl. The IRSA role ARNs come from this
# stack's IAM roles at apply time, so the account ID never lands in git.

data "aws_eks_cluster_auth" "this" {
  name = module.eks.cluster_name
}

provider "helm" {
  kubernetes {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    token                  = data.aws_eks_cluster_auth.this.token
  }
}

provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
  token                  = data.aws_eks_cluster_auth.this.token
}

resource "helm_release" "argocd" {
  count = var.bootstrap_k8s ? 1 : 0

  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.12"
  namespace        = "argocd"
  create_namespace = true
  values           = [file("${path.module}/../../k8s/argocd/values.yaml")]
}

resource "helm_release" "argocd_apps" {
  count = var.bootstrap_k8s ? 1 : 0

  name       = "argocd-apps"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"
  namespace  = "argocd"

  values = [templatefile("${path.module}/../../k8s/argocd/apps.yaml.tpl", {
    kyverno_role_arn          = aws_iam_role.kyverno_ecr_read_irsa.arn
    external_secrets_role_arn = aws_iam_role.external_secrets_irsa.arn
    fluent_bit_role_arn       = aws_iam_role.fluent_bit_irsa.arn
  })]

  depends_on = [helm_release.argocd]
}
