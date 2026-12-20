module "eks" {
  source = "terraform-aws-modules/eks/aws"
  # Pinned to the exact resolved version by terraform/cluster/.terraform.lock.hcl
  # after the first `terraform init`.
  version = "~> 20.31"

  cluster_name    = var.cluster_name
  cluster_version = "1.37"

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  # No public EKS endpoint (CLAUDE.md safe mode: no public endpoints by default).
  # kubectl reaches it through a bastion/SSM port-forward, not decided yet; see
  # terraform/README.md.
  cluster_endpoint_public_access  = false
  cluster_endpoint_private_access = true

  # EKS Auto Mode: AWS runs the node pools; no managed node groups or launch
  # templates to define here.
  cluster_compute_config = {
    enabled    = true
    node_pools = ["general-purpose"]
  }

  cluster_encryption_config = {
    resources        = ["secrets"]
    provider_key_arn = data.terraform_remote_state.foundation.outputs.eks_secrets_kms_key_arn
  }

  # The module defaults to creating its own KMS key for cluster_encryption_config;
  # skip that since we already pass foundation's key as provider_key_arn above.
  create_kms_key = false

  # IRSA OIDC provider, enabled so Kyverno can get ECR read through its service
  # account token. This works on EKS Auto Mode, where the Pod Identity agent
  # DaemonSet runs on zero nodes. The apply role's grant for this provider is
  # scoped to this region's EKS issuer (terraform/foundation).
  enable_irsa = true

  # Lets the SSM tunnel host reach the API server; nothing else gets a rule here.
  cluster_security_group_additional_rules = {
    bastion_https = {
      description              = "SSM tunnel host to EKS API"
      protocol                 = "tcp"
      from_port                = 443
      to_port                  = 443
      type                     = "ingress"
      source_security_group_id = aws_security_group.bastion.id
    }
  }

  # Only Jay gets cluster-admin access; no one and nothing else.
  access_entries = {
    jay = {
      principal_arn = var.jay_iam_principal_arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  # The identity that runs `terraform apply` (HCP Terraform's own role on first apply,
  # or Jay's admin session) also needs access to avoid a lockout; it's revocable later.
  enable_cluster_creator_admin_permissions = true
}
