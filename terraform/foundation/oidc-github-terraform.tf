# GitHub Actions roles for running Terraform itself (replacing HCP Terraform's
# dynamic credentials, moved off after HashiCorp's own HCP Terraform environment had
# a security incident, Dec 2026). Reuses the GitHub OIDC provider already created in
# oidc-github.tf for the supply-chain workflow.
#
# Two separate roles, not one, because they need very different trust:
#   - Plan can run on a PR or on main, read-only-ish, and should need no human gate.
#   - Apply can create/change/destroy real infrastructure, so its trust is restricted
#     to GitHub's "environment:" OIDC claim, which only appears for a job that
#     declares `environment: terraform-apply` - and that environment is configured
#     in GitHub with Jay as a required reviewer. The IAM trust policy itself can't
#     see who approved; that approval gate lives in GitHub, this just narrows which
#     jobs can even request the role's credentials in the first place.
#
# Bootstrap note: same as oidc-hcp.tf - the very first apply of this file (and of
# terraform/bootstrap) needs Jay's own AWS session, not these roles.

data "aws_iam_policy_document" "github_actions_tf_plan_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "repo:${var.github_repo}:ref:refs/heads/main",
        "repo:${var.github_repo}:pull_request",
      ]
    }
  }
}

resource "aws_iam_role" "github_actions_tf_plan" {
  name               = "${var.project}-github-actions-tf-plan"
  assume_role_policy = data.aws_iam_policy_document.github_actions_tf_plan_trust.json
}

# Plan only needs to read AWS state to compute a diff, plus read/write the state
# bucket+lock table (a plan still takes a lock and may refresh+save state). No
# iam:Create*/Delete*/Put* actions at all - apply is the only role that can change
# anything.
resource "aws_iam_role_policy_attachment" "github_actions_tf_plan_read" {
  role       = aws_iam_role.github_actions_tf_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "github_actions_tf_apply_trust" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Only a job that declares `environment: terraform-apply` gets this claim, and
    # only on main - no PR run can ever assume this role, whatever it declares.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repo}:environment:terraform-apply"]
    }
  }
}

resource "aws_iam_role" "github_actions_tf_apply" {
  name               = "${var.project}-github-actions-tf-apply"
  assume_role_policy = data.aws_iam_policy_document.github_actions_tf_apply_trust.json
}

# Same permission shape as the old jerney-hcp-terraform role (oidc-hcp.tf):
# PowerUserAccess plus the same narrowly-scoped IAM statements, including the same
# explicit self-escalation Deny. Kept as a near-duplicate rather than a shared module
# so the two roles' trust policies (and their histories) stay independently
# readable - this is a security-sensitive role, not a place to be clever with DRY.
resource "aws_iam_role_policy_attachment" "github_actions_tf_apply_power_user" {
  role       = aws_iam_role.github_actions_tf_apply.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "github_actions_tf_apply_iam_scoped" {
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

  # Same reasoning as oidc-hcp.tf's DenySelfEscalation: this role's own name matches
  # the "jerney-*" prefix ManageProjectRoles grants against, so without this explicit
  # Deny it could rewrite its own trust policy or attach itself a wider policy.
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
    resources = [aws_iam_role.github_actions_tf_apply.arn]
  }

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
    sid       = "ListOidcProviders"
    effect    = "Allow"
    actions   = ["iam:ListOpenIDConnectProviders"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "github_actions_tf_apply_iam_scoped" {
  name   = "${var.project}-github-actions-tf-apply-iam"
  role   = aws_iam_role.github_actions_tf_apply.id
  policy = data.aws_iam_policy_document.github_actions_tf_apply_iam_scoped.json
}

# Both roles need direct access to the state bucket/lock table: PowerUserAccess and
# ReadOnlyAccess both exclude most IAM, but they DO cover S3/DynamoDB/KMS - except the
# state bucket's own KMS key, which is why this is explicit rather than assumed.
data "aws_iam_policy_document" "terraform_state_access" {
  statement {
    sid    = "StateBucketReadWrite"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:ListBucket",
    ]
    resources = [
      "arn:aws:s3:::${var.project}-terraform-state-*",
      "arn:aws:s3:::${var.project}-terraform-state-*/*",
    ]
  }

  statement {
    sid       = "LockTable"
    effect    = "Allow"
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem"]
    resources = ["arn:aws:dynamodb:*:*:table/${var.project}-terraform-locks"]
  }

  statement {
    sid       = "StateBucketKmsKey"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey", "kms:DescribeKey"]
    resources = ["arn:aws:kms:${var.aws_region}:${data.aws_caller_identity.current.account_id}:alias/${var.project}-terraform-state"]
  }
}

resource "aws_iam_role_policy" "github_actions_tf_plan_state_access" {
  name   = "${var.project}-github-actions-tf-state-access"
  role   = aws_iam_role.github_actions_tf_plan.id
  policy = data.aws_iam_policy_document.terraform_state_access.json
}

resource "aws_iam_role_policy" "github_actions_tf_apply_state_access" {
  name   = "${var.project}-github-actions-tf-state-access"
  role   = aws_iam_role.github_actions_tf_apply.id
  policy = data.aws_iam_policy_document.terraform_state_access.json
}
