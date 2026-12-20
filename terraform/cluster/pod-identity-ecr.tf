# Read-only ECR access for in-cluster controllers that verify or pick image tags.
# Pod Identity gives each service account a short-lived role. No long-lived keys.
#
# Consumers:
#   - Kyverno (verify-jerney-image-signatures). Helm chart service accounts
#     kyverno-admission-controller and kyverno-background-controller in namespace kyverno.
#   - Argo CD Image Updater (writes new image tags to the jerney Application).
#     Service account argocd-image-updater in namespace argocd.

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "pod_identity_trust" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "ecr_read" {
  statement {
    sid       = "EcrAuthToken"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "EcrReadJerneyRepos"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:DescribeRepositories",
      "ecr:GetDownloadUrlForLayer",
      "ecr:ListImages",
    ]
    resources = [
      "arn:aws:ecr:${var.aws_region}:${data.aws_caller_identity.current.account_id}:repository/jerney/*",
    ]
  }
}

resource "aws_iam_role" "ecr_read_pod_identity" {
  name               = "${var.cluster_name}-ecr-read-pod-identity"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "ecr_read_pod_identity" {
  name   = "ecr-read-jerney"
  role   = aws_iam_role.ecr_read_pod_identity.id
  policy = data.aws_iam_policy_document.ecr_read.json
}

resource "aws_eks_pod_identity_association" "kyverno_admission" {
  cluster_name    = module.eks.cluster_name
  namespace       = "kyverno"
  service_account = "kyverno-admission-controller"
  role_arn        = aws_iam_role.ecr_read_pod_identity.arn
}

resource "aws_eks_pod_identity_association" "kyverno_background" {
  cluster_name    = module.eks.cluster_name
  namespace       = "kyverno"
  service_account = "kyverno-background-controller"
  role_arn        = aws_iam_role.ecr_read_pod_identity.arn
}

resource "aws_eks_pod_identity_association" "image_updater" {
  cluster_name    = module.eks.cluster_name
  namespace       = "argocd"
  service_account = "argocd-image-updater"
  role_arn        = aws_iam_role.ecr_read_pod_identity.arn
}
