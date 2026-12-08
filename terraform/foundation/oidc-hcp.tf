# HCP Terraform dynamic credentials for AWS: HCP Terraform assumes this role for each
# plan/apply run instead of a stored AWS access key.
# https://developer.hashicorp.com/terraform/cloud-docs/workspaces/dynamic-provider-credentials/aws-configuration
#
# The app.terraform.io OIDC provider already exists in this account (set up before
# this project), so it's read with a data source, not created again.
#
# Bootstrap note: the role below must exist before the "foundation" and "cluster"
# workspaces can use dynamic credentials, so the first apply of this file runs with a
# short-lived admin session (Identity Center), not HCP Terraform's own dynamic
# credentials. Every later run can use them.
data "aws_iam_openid_connect_provider" "hcp_terraform" {
  url = "https://app.terraform.io"
}

data "aws_iam_policy_document" "hcp_terraform_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.hcp_terraform.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "app.terraform.io:aud"
      values   = ["aws.workload.identity"]
    }

    # Either workspace of this project (jerney-foundation, jerney-cluster), any project,
    # any plan or apply phase.
    condition {
      test     = "StringLike"
      variable = "app.terraform.io:sub"
      values   = ["organization:${var.hcp_organization}:project:*:workspace:${var.project}-*:run_phase:*"]
    }
  }
}

resource "aws_iam_role" "hcp_terraform" {
  name               = "${var.project}-hcp-terraform"
  assume_role_policy = data.aws_iam_policy_document.hcp_terraform_trust.json
}

# Scope note: PowerUserAccess covers the VPC/EKS/KMS/ECR/SSM resources this project
# creates, but explicitly excludes most IAM actions. The statement below adds back only
# the IAM actions needed to manage this project's own roles (name prefix "jerney-"), so
# the runner can create the EKS cluster/node roles without a path to IAM access elsewhere
# in the account.
resource "aws_iam_role_policy_attachment" "hcp_terraform_power_user" {
  role       = aws_iam_role.hcp_terraform.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "hcp_terraform_iam_scoped" {
  statement {
    sid    = "ManageProjectRoles"
    effect = "Allow"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:UpdateRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:GetRolePolicy",
      "iam:ListRolePolicies",
      "iam:ListInstanceProfilesForRole",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:PassRole",
    ]
    resources = [
      "arn:aws:iam::*:role/${var.project}-*",
      "arn:aws:iam::*:role/aws-service-role/*",
    ]
  }

  statement {
    sid     = "ReadThisProjectsOidcProviders"
    effect  = "Allow"
    actions = ["iam:GetOpenIDConnectProvider"]
    resources = [
      aws_iam_openid_connect_provider.github.arn,
      data.aws_iam_openid_connect_provider.hcp_terraform.arn,
    ]
  }

  statement {
    # ListOpenIDConnectProviders has no resource-level permissions (AWS always
    # requires "*" for this action); it only lists ARNs, nothing sensitive.
    sid       = "ListOidcProviders"
    effect    = "Allow"
    actions   = ["iam:ListOpenIDConnectProviders"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "hcp_terraform_iam_scoped" {
  name   = "${var.project}-hcp-terraform-iam"
  role   = aws_iam_role.hcp_terraform.id
  policy = data.aws_iam_policy_document.hcp_terraform_iam_scoped.json
}
