# One-time: rebuild this root's state from what actually exists in AWS.
#
# The previous state lived in HCP Terraform, which had a security incident in December
# 2026. Rather than copy that state into S3 (and trust whatever HCP holds), the first
# `terraform plan` against the new S3 backend imports each live resource straight from
# AWS. Expected first plan: N to import, the new CI roles to add, nothing to destroy
# (see terraform/README.md, "Moving off HCP Terraform").
#
# Import blocks are no-ops once the resources are in state; delete this file in a
# follow-up PR after the migration apply.

data "aws_kms_alias" "existing_eks_secrets" {
  name = "alias/${var.project}-eks-secrets"
}

data "aws_kms_alias" "existing_ecr" {
  name = "alias/${var.project}-ecr"
}

import {
  to = aws_kms_key.eks_secrets
  id = data.aws_kms_alias.existing_eks_secrets.target_key_id
}

import {
  to = aws_kms_alias.eks_secrets
  id = "alias/${var.project}-eks-secrets"
}

import {
  to = aws_kms_key.ecr
  id = data.aws_kms_alias.existing_ecr.target_key_id
}

import {
  to = aws_kms_alias.ecr
  id = "alias/${var.project}-ecr"
}

import {
  for_each = toset(local.ecr_repos)
  to       = aws_ecr_repository.app[each.key]
  id       = "${var.project}/${each.key}"
}

import {
  for_each = toset(local.ecr_repos)
  to       = aws_ecr_lifecycle_policy.app[each.key]
  id       = "${var.project}/${each.key}"
}

import {
  to = aws_iam_openid_connect_provider.github
  id = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

import {
  to = aws_iam_role.github_actions
  id = "${var.project}-github-actions"
}

import {
  to = aws_iam_role_policy.github_actions
  id = "${var.project}-github-actions:${var.project}-github-actions"
}
