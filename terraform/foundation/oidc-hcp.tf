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

locals {
  hcp_project_name = "Default Project"
  hcp_workspaces   = ["jerney-foundation", "jerney-cluster"]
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

    # Exactly this project, in exactly these two workspaces, either run phase.
    condition {
      test     = "StringEquals"
      variable = "app.terraform.io:sub"
      values = flatten([
        for ws in local.hcp_workspaces : [
          "organization:${var.hcp_organization}:project:${local.hcp_project_name}:workspace:${ws}:run_phase:plan",
          "organization:${var.hcp_organization}:project:${local.hcp_project_name}:workspace:${ws}:run_phase:apply",
        ]
      ])
    }
  }
}

resource "aws_iam_role" "hcp_terraform" {
  name               = "${var.project}-hcp-terraform"
  assume_role_policy = data.aws_iam_policy_document.hcp_terraform_trust.json
}

# Scope note: PowerUserAccess covers the VPC/EKS/KMS/ECR/SSM resources this project
# creates, but explicitly excludes most IAM actions. The statements below add back only
# what's needed to manage this project's own roles, inline/managed policies and
# instance profiles (name prefix "jerney-"), with an explicit Deny that stops this role
# from ever modifying itself — closing the self-escalation path a broad
# "role/jerney-*" grant would otherwise open, since this role's own name
# ("jerney-hcp-terraform") matches that same prefix.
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
      "iam:UpdateAssumeRolePolicy",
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
    resources = ["arn:aws:iam::*:role/${var.project}-*"]
  }

  # Explicit Deny beats the Allow above for this one role: whatever "ManageProjectRoles"
  # is later widened to, this role can never attach a policy to itself, change its own
  # trust policy, or delete/recreate itself.
  statement {
    sid    = "DenySelfEscalation"
    effect = "Deny"
    actions = [
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:UpdateAssumeRolePolicy",
      "iam:DeleteRole",
      "iam:TagRole",
      "iam:UntagRole",
    ]
    resources = [aws_iam_role.hcp_terraform.arn]
  }

  # The EKS module manages its own customer-managed policies (cluster/node roles), not
  # just AWS managed policy attachments.
  statement {
    sid    = "ManageProjectPolicies"
    effect = "Allow"
    actions = [
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:GetPolicy",
      "iam:GetPolicyVersion",
      "iam:ListPolicyVersions",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:TagPolicy",
      "iam:UntagPolicy",
    ]
    resources = ["arn:aws:iam::*:policy/${var.project}-*"]
  }

  # The SSM tunnel host's instance profile (terraform/cluster/bastion.tf).
  statement {
    sid    = "ManageProjectInstanceProfiles"
    effect = "Allow"
    actions = [
      "iam:CreateInstanceProfile",
      "iam:DeleteInstanceProfile",
      "iam:GetInstanceProfile",
      "iam:AddRoleToInstanceProfile",
      "iam:RemoveRoleFromInstanceProfile",
      "iam:TagInstanceProfile",
    ]
    resources = ["arn:aws:iam::*:instance-profile/${var.project}-*"]
  }

  # EKS Auto Mode and ECR each depend on an AWS service-linked role; this is the one
  # IAM action whose resource is never under "jerney-*", so it gets its own narrow
  # statement rather than widening ManageProjectRoles to aws-service-role/*.
  statement {
    sid       = "CreateServiceLinkedRoles"
    effect    = "Allow"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::*:role/aws-service-role/*"]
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
