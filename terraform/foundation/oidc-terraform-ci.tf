# Roles the Terraform workflow (.github/workflows/terraform.yml) assumes through GitHub
# OIDC. They replace the HCP Terraform role (jerney-hcp-terraform), removed after the
# December 2026 HCP Terraform security incident: no third party can mint a token that
# reaches this account any more.
#
# Two roles, split by blast radius:
#   jerney-tf-plan   Read-only. Any pull request in this repo, and plans from main.
#                    Can read Terraform state and write only state lock files.
#   jerney-tf-apply  Changes infrastructure. Only a job running in the GitHub
#                    environment "terraform-apply", which is limited to main and needs
#                    Jay's approval before the job starts.
#
# Bootstrap note: both roles are created by this root, so the first apply of this file
# runs locally with Jay's Identity Center session (terraform/README.md, "Bootstrap").
# Changes to the apply role itself also run locally: it is denied editing itself.

data "terraform_remote_state" "state_backend" {
  backend = "s3"

  config = {
    bucket = "jerney-devsecops-tfstate"
    key    = "state-backend/terraform.tfstate"
    region = "us-east-1"
  }
}

locals {
  state_bucket_arn  = data.terraform_remote_state.state_backend.outputs.state_bucket_arn
  state_kms_key_arn = data.terraform_remote_state.state_backend.outputs.state_kms_key_arn
  state_logs_arn    = data.terraform_remote_state.state_backend.outputs.state_logs_bucket_arn
}

# ---------------------------------------------------------------------------
# Plan role (read-only)
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "terraform_plan_trust" {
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

    # Pull requests from branches of this repo (GitHub issues no OIDC token to workflows
    # triggered from forks), and manual plans run from main.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "${var.github_oidc_sub_prefix}:pull_request",
        "${var.github_oidc_sub_prefix}:ref:refs/heads/main",
      ]
    }
  }
}

resource "aws_iam_role" "terraform_plan" {
  name                 = "${var.project}-tf-plan"
  description          = "Terraform plans from GitHub Actions (read-only)"
  assume_role_policy   = data.aws_iam_policy_document.terraform_plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "terraform_plan_read_only" {
  role       = aws_iam_role.terraform_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "terraform_plan_state" {
  statement {
    sid       = "ListStateBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]
  }

  statement {
    sid       = "ReadState"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = ["${local.state_bucket_arn}/*"]
  }

  # `terraform plan` takes the state lock, so the plan role writes and deletes the lock
  # file next to each state object, and nothing else in the bucket.
  statement {
    sid       = "WriteStateLockFilesOnly"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/*.tflock"]
  }

  statement {
    sid    = "UseStateKey"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey",
    ]
    resources = [local.state_kms_key_arn]
  }

  # ReadOnlyAccess includes ssm:GetParameter and secretsmanager:Describe*, but a read-only
  # plan has no reason to decrypt anything except its own state. This keeps a pull
  # request's workflow from reading SecureString parameters (the Snyk token) or any
  # other KMS-encrypted secret in the account.
  statement {
    sid           = "DenyDecryptExceptState"
    effect        = "Deny"
    actions       = ["kms:Decrypt"]
    not_resources = [local.state_kms_key_arn]
  }

  statement {
    sid       = "DenySecretValues"
    effect    = "Deny"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["*"]
  }

  # Only AWS's public parameters (the cluster's tunnel host reads its AMI ID from
  # /aws/service/ami-amazon-linux-latest/...), never this account's own.
  statement {
    sid    = "DenyAccountParameters"
    effect = "Deny"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
    ]
    not_resources = ["arn:aws:ssm:*::parameter/aws/service/*"]
  }
}

resource "aws_iam_role_policy" "terraform_plan_state" {
  name   = "${var.project}-tf-plan-state"
  role   = aws_iam_role.terraform_plan.id
  policy = data.aws_iam_policy_document.terraform_plan_state.json
}

# ---------------------------------------------------------------------------
# Apply role
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "terraform_apply_trust" {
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

    # Only jobs in the "terraform-apply" environment. The environment's protection rules
    # (main only, required reviewer) are what make this an approval gate.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${var.github_oidc_sub_prefix}:environment:terraform-apply"]
    }
  }
}

resource "aws_iam_role" "terraform_apply" {
  name                 = "${var.project}-tf-apply"
  description          = "Terraform applies from GitHub Actions (terraform-apply environment only)"
  assume_role_policy   = data.aws_iam_policy_document.terraform_apply_trust.json
  max_session_duration = 3600
}

# Scope note: PowerUserAccess covers the VPC/EKS/KMS/ECR/S3 resources this project
# creates, but excludes most IAM actions. The statements below add back only what's
# needed to manage this project's own roles, policies and instance profiles (name prefix
# "jerney-"), with explicit Denies that stop this role from editing itself or the state
# backend.
resource "aws_iam_role_policy_attachment" "terraform_apply_power_user" {
  role       = aws_iam_role.terraform_apply.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

data "aws_iam_policy_document" "terraform_apply_scoped" {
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

  # Explicit Deny beats the Allow above for this one role: it can never attach a policy
  # to itself, change its own trust policy, or delete/recreate itself.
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
    resources = [aws_iam_role.terraform_apply.arn]
  }

  # The state backend (terraform/state-backend) is only ever changed locally by Jay.
  # PowerUserAccess would otherwise let a CI apply delete old state versions, turn off
  # versioning, or schedule the state key for deletion.
  statement {
    sid    = "DenyStateBackendTampering"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket",
      "s3:DeleteBucketPolicy",
      "s3:PutBucketPolicy",
      "s3:PutBucketVersioning",
      "s3:PutLifecycleConfiguration",
      "s3:PutEncryptionConfiguration",
      "s3:PutBucketPublicAccessBlock",
      "s3:PutBucketOwnershipControls",
      "s3:DeleteObjectVersion",
      "s3:PutBucketLogging",
    ]
    resources = [
      local.state_bucket_arn,
      "${local.state_bucket_arn}/*",
      local.state_logs_arn,
      "${local.state_logs_arn}/*",
    ]
  }

  # DeleteObject is split out so the S3 native lock (<key>.tflock) can be released at the
  # end of an apply; denying it on the lock left every run's state locked. Only the locks of
  # the two roots CI runs (foundation, cluster) are excepted; the state-backend lock stays
  # denied because that root is only run locally. DeleteObjectVersion above still blocks
  # version deletion on everything, lock files included.
  #
  # IAM does not allow resources and not_resources in one statement, so this Deny covers
  # s3:DeleteObject on EVERY S3 object in the account, not just the state buckets. That is
  # deliberate and only more restrictive. If a future root needs this role to delete objects
  # in another bucket, add that bucket's object ARN to not_resources.
  statement {
    sid     = "DenyStateObjectDeletionExceptLocks"
    effect  = "Deny"
    actions = ["s3:DeleteObject"]
    not_resources = [
      "${local.state_bucket_arn}/foundation/*.tflock",
      "${local.state_bucket_arn}/cluster/*.tflock",
    ]
  }

  statement {
    sid    = "DenyStateKeyTampering"
    effect = "Deny"
    actions = [
      "kms:ScheduleKeyDeletion",
      "kms:DisableKey",
      "kms:PutKeyPolicy",
      "kms:DisableKeyRotation",
      "kms:CreateGrant",
    ]
    resources = [local.state_kms_key_arn]
  }

  # The EKS module manages its own customer-managed policies (cluster/node roles).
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

  # EKS Auto Mode and ECR each depend on an AWS service-linked role.
  statement {
    sid       = "CreateServiceLinkedRoles"
    effect    = "Allow"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::*:role/aws-service-role/*"]
  }

  # Foundation manages the GitHub OIDC provider; refreshing it needs Get on it.
  statement {
    sid       = "ReadGithubOidcProvider"
    effect    = "Allow"
    actions   = ["iam:GetOpenIDConnectProvider"]
    resources = [aws_iam_openid_connect_provider.github.arn]
  }

  statement {
    # ListOpenIDConnectProviders has no resource-level permissions (AWS always
    # requires "*" for this action); it only lists ARNs, nothing sensitive.
    sid       = "ListOidcProviders"
    effect    = "Allow"
    actions   = ["iam:ListOpenIDConnectProviders"]
    resources = ["*"]
  }

  # The cluster's IRSA OIDC provider (terraform/cluster, enable_irsa = true). Scoped to
  # this region's EKS issuer, so it cannot create providers for other issuers.
  statement {
    sid    = "ManageClusterOidcProvider"
    effect = "Allow"
    actions = [
      "iam:CreateOpenIDConnectProvider",
      "iam:DeleteOpenIDConnectProvider",
      "iam:GetOpenIDConnectProvider",
      "iam:TagOpenIDConnectProvider",
      "iam:UntagOpenIDConnectProvider",
      "iam:UpdateOpenIDConnectProviderThumbprint",
    ]
    resources = ["arn:aws:iam::*:oidc-provider/oidc.eks.${var.aws_region}.amazonaws.com/id/*"]
  }
}

resource "aws_iam_role_policy" "terraform_apply_scoped" {
  name   = "${var.project}-tf-apply-iam"
  role   = aws_iam_role.terraform_apply.id
  policy = data.aws_iam_policy_document.terraform_apply_scoped.json
}
