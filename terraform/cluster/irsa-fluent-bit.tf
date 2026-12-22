# Write-only CloudWatch Logs access for Fluent Bit, through IRSA (EKS Auto Mode runs no Pod
# Identity agent nodes, so Pod Identity cannot be used here).
# Trust: only the fluent-bit service account in the logging namespace can assume this role.
# Log group is created here with 7-day retention; the role can write only to that group.

resource "aws_cloudwatch_log_group" "jerney_containers" {
  name              = "/jerney/${var.cluster_name}/containers"
  retention_in_days = 7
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
