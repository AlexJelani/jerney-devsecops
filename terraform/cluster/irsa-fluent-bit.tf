# Write-only CloudWatch Logs access for Fluent Bit, through IRSA (EKS Auto Mode runs no Pod
# Identity agent nodes, so Pod Identity cannot be used here).
# Trust: only the fluent-bit service account in the logging namespace can assume this role.
# Log group is created here with 7-day retention; the role can write only to that group.
# Encrypted with a cluster-owned KMS key, destroyed with the cluster (no foundation change needed).

data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_iam_policy_document" "logs_kms" {
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
  statement {
    sid       = "CloudWatchLogsUse"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${data.aws_region.current.name}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:log-group:/jerney/${var.cluster_name}/containers"]
    }
  }
}

resource "aws_kms_key" "logs" {
  description         = "CloudWatch Logs encryption for Fluent Bit container logs"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.logs_kms.json
}

resource "aws_cloudwatch_log_group" "jerney_containers" {
  name              = "/jerney/${var.cluster_name}/containers"
  retention_in_days = 7
  kms_key_id        = aws_kms_key.logs.arn
}

data "aws_iam_policy_document" "fluent_bit_irsa_trust" {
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
      values   = ["system:serviceaccount:logging:fluent-bit"]
    }
  }
}

data "aws_iam_policy_document" "fluent_bit_write" {
  statement {
    sid     = "CreateAndWriteJerneyLogs"
    actions = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
    resources = [
      aws_cloudwatch_log_group.jerney_containers.arn,
      "${aws_cloudwatch_log_group.jerney_containers.arn}:*",
    ]
  }
}

resource "aws_iam_role" "fluent_bit_irsa" {
  name               = "${var.cluster_name}-fluent-bit-irsa"
  assume_role_policy = data.aws_iam_policy_document.fluent_bit_irsa_trust.json
}

resource "aws_iam_role_policy" "fluent_bit_write" {
  name   = "cloudwatch-write-jerney-containers"
  role   = aws_iam_role.fluent_bit_irsa.id
  policy = data.aws_iam_policy_document.fluent_bit_write.json
}
