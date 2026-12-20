# ECR read for Kyverno through IRSA. Kyverno's image-signature policy runs in the
# admission and background controllers, so both service accounts are trusted.
# Only these two service accounts in the kyverno namespace can assume this role.

data "aws_iam_policy_document" "irsa_kyverno_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider}:sub"
      values = [
        "system:serviceaccount:kyverno:kyverno-admission-controller",
        "system:serviceaccount:kyverno:kyverno-background-controller",
      ]
    }
  }
}

resource "aws_iam_role" "kyverno_ecr_read_irsa" {
  name               = "${var.cluster_name}-kyverno-ecr-read-irsa"
  assume_role_policy = data.aws_iam_policy_document.irsa_kyverno_trust.json
}

resource "aws_iam_role_policy" "kyverno_ecr_read_irsa" {
  name   = "ecr-read-jerney"
  role   = aws_iam_role.kyverno_ecr_read_irsa.id
  policy = data.aws_iam_policy_document.ecr_read.json
}
