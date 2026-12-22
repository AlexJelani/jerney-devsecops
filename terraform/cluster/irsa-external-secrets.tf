# Read access to one Secrets Manager secret for External Secrets Operator, through IRSA.
# EKS Auto Mode runs no Pod Identity agent nodes, so Pod Identity cannot be used here (see
# eks-gitops-operations). Only the external-secrets service account in the external-secrets
# namespace can assume this role.
#
# Consumer: External Secrets Operator (k8s/argocd/external-secrets-application.yaml).
# Secret: jerney/alertmanager/telegram, created by hand and not managed here, so no secret value
# ever enters Terraform state. Uses the default aws/secretsmanager KMS key, so no kms:Decrypt.

data "aws_iam_policy_document" "external_secrets_irsa_trust" {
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
      values   = ["system:serviceaccount:external-secrets:external-secrets"]
    }
  }
}

data "aws_iam_policy_document" "external_secrets_read" {
  statement {
    sid = "ReadAlertmanagerTelegramSecret"
    actions = [
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetSecretValue",
    ]
    # Secrets Manager appends a random 6-character suffix to secret ARNs.
    resources = [
      "arn:aws:secretsmanager:${var.aws_region}:${data.aws_caller_identity.current.account_id}:secret:jerney/alertmanager/telegram-??????",
    ]
  }
}

resource "aws_iam_role" "external_secrets_irsa" {
  name               = "${var.cluster_name}-external-secrets-irsa"
  assume_role_policy = data.aws_iam_policy_document.external_secrets_irsa_trust.json
}

resource "aws_iam_role_policy" "external_secrets_read" {
  name   = "secretsmanager-read-alertmanager-telegram"
  role   = aws_iam_role.external_secrets_irsa.id
  policy = data.aws_iam_policy_document.external_secrets_read.json
}
