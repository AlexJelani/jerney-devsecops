# Role for the nightly cluster destroy (.github/workflows/nightly-destroy.yml).
#
# It runs without an approval click, so it is separate from jerney-tf-apply and can do far
# less: read the account, delete what terraform/cluster creates, and save the cluster state.
# It can't create anything, and can't touch foundation or the state backend.
#
# Trust: only jobs in the GitHub environment "nightly-destroy". That environment must be
# limited to main BEFORE this role is applied: GitHub creates a missing environment on first
# use with no rules, which would let any branch use this role.

data "aws_iam_policy_document" "nightly_destroy_trust" {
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
      values   = ["${var.github_oidc_sub_prefix}:environment:nightly-destroy"]
    }
  }
}

resource "aws_iam_role" "nightly_destroy" {
  name                 = "${var.project}-tf-nightly-destroy"
  description          = "Nightly destroy of the cluster stack from GitHub Actions (delete only)"
  assume_role_policy   = data.aws_iam_policy_document.nightly_destroy_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "nightly_destroy_read_only" {
  role       = aws_iam_role.nightly_destroy.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Same state access and secret denies as the plan role: read state, write only lock files.
resource "aws_iam_role_policy" "nightly_destroy_state" {
  name   = "${var.project}-tf-nightly-destroy-state"
  role   = aws_iam_role.nightly_destroy.id
  policy = data.aws_iam_policy_document.terraform_plan_state.json
}

data "aws_iam_policy_document" "nightly_destroy" {
  statement {
    sid       = "SaveClusterState"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${local.state_bucket_arn}/cluster/terraform.tfstate"]
  }

  # Network resources carry the cluster root's default tags (terraform/cluster/main.tf).
  statement {
    sid    = "DeleteClusterNetwork"
    effect = "Allow"
    actions = [
      "ec2:DeleteInternetGateway",
      "ec2:DeleteNatGateway",
      "ec2:DeleteRoute",
      "ec2:DeleteRouteTable",
      "ec2:DeleteSecurityGroup",
      "ec2:DeleteSubnet",
      "ec2:DeleteVpc",
      "ec2:DetachInternetGateway",
      "ec2:DisassociateRouteTable",
      "ec2:ReleaseAddress",
      "ec2:RevokeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = [var.project]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Workspace"
      values   = ["cluster"]
    }
  }

  # Database disks that Kubernetes created. Terraform doesn't know them, so they outlive the cluster.
  statement {
    sid       = "DeleteClusterVolumes"
    effect    = "Allow"
    actions   = ["ec2:DeleteVolume"]
    resources = ["arn:aws:ec2:${var.aws_region}:*:volume/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/eks:eks-cluster-name"
      values   = ["${var.project}-dev"]
    }
  }

  statement {
    sid    = "DeleteCluster"
    effect = "Allow"
    actions = [
      "eks:DeleteAccessEntry",
      "eks:DeleteAddon",
      "eks:DeleteCluster",
      "eks:DeletePodIdentityAssociation",
      "eks:DisassociateAccessPolicy",
    ]
    resources = [
      "arn:aws:eks:${var.aws_region}:*:cluster/${var.project}-dev",
      "arn:aws:eks:${var.aws_region}:*:*/${var.project}-dev/*",
    ]
  }

  statement {
    sid     = "DeleteClusterLogs"
    effect  = "Allow"
    actions = ["logs:DeleteLogGroup"]
    resources = [
      "arn:aws:logs:${var.aws_region}:*:log-group:/aws/eks/${var.project}-dev/*",
      "arn:aws:logs:${var.aws_region}:*:log-group:/${var.project}/${var.project}-dev/*",
    ]
  }

  # The cluster's own log key only. Foundation's keys are tagged Workspace=foundation.
  statement {
    sid       = "ScheduleClusterKeyDeletion"
    effect    = "Allow"
    actions   = ["kms:ScheduleKeyDeletion"]
    resources = ["arn:aws:kms:${var.aws_region}:*:key/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Workspace"
      values   = ["cluster"]
    }
  }

  statement {
    sid    = "DeleteClusterRolesAndPolicies"
    effect = "Allow"
    actions = [
      "iam:DeletePolicy",
      "iam:DeletePolicyVersion",
      "iam:DeleteRole",
      "iam:DeleteRolePolicy",
      "iam:DetachRolePolicy",
    ]
    resources = [
      "arn:aws:iam::*:policy/${var.project}-dev-*",
      "arn:aws:iam::*:role/${var.project}-dev-*",
    ]
  }

  statement {
    sid       = "DeleteClusterOidcProvider"
    effect    = "Allow"
    actions   = ["iam:DeleteOpenIDConnectProvider"]
    resources = ["arn:aws:iam::*:oidc-provider/oidc.eks.${var.aws_region}.amazonaws.com/id/*"]
  }
}

resource "aws_iam_role_policy" "nightly_destroy" {
  name   = "${var.project}-tf-nightly-destroy"
  role   = aws_iam_role.nightly_destroy.id
  policy = data.aws_iam_policy_document.nightly_destroy.json
}
