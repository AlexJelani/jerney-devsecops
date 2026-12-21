# Read access to one Secrets Manager secret for External Secrets Operator.
# Pod Identity gives the ESO controller's service account a short-lived role. No long-lived keys.
#
# Consumer: External Secrets Operator (k8s/argocd/external-secrets-application.yaml),
# service account external-secrets in namespace external-secrets.
# Secret: jerney/alertmanager/telegram (Alertmanager's Telegram bot token and chat ID), created
# by hand and not managed here, so no secret value ever enters Terraform state.
# Uses the default aws/secretsmanager KMS key, so no kms:Decrypt grant is needed.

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

resource "aws_iam_role" "external_secrets_pod_identity" {
  name               = "${var.cluster_name}-external-secrets-pod-identity"
  assume_role_policy = data.aws_iam_policy_document.pod_identity_trust.json
}

resource "aws_iam_role_policy" "external_secrets_read" {
  name   = "secretsmanager-read-alertmanager-telegram"
  role   = aws_iam_role.external_secrets_pod_identity.id
  policy = data.aws_iam_policy_document.external_secrets_read.json
}

resource "aws_eks_pod_identity_association" "external_secrets" {
  cluster_name    = module.eks.cluster_name
  namespace       = "external-secrets"
  service_account = "external-secrets"
  role_arn        = aws_iam_role.external_secrets_pod_identity.arn
}
