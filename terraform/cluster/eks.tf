module "eks" {
  source = "terraform-aws-modules/eks/aws"
  # Pinned to the exact resolved version by terraform/cluster/.terraform.lock.hcl
  # after the first `terraform init`.
  version = "~> 20.31"

  cluster_name    = var.cluster_name
  cluster_version = "1.37"

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  # Pinned because the DNS address comes from it: EKS Auto Mode serves DNS on the .10 address
  # (172.20.0.10), and allow-dns-egress in k8s/network-policies.yaml names that address. Left
  # unset, EKS picks a range itself. Changing this replaces the cluster.
  cluster_service_ipv4_cidr = "172.20.0.0/16"

  # Public endpoint, restricted to the owner's address (var.api_allowed_cidrs) and,
  # if set, the Hermes server's (var.hermes_api_cidr, view-only login). Replaces the
  # bastion/SSM tunnel. This is an explicit exception to CLAUDE.md's no-public-endpoint default,
  # approved by the owner for a dev cluster. Private access stays on for in-VPC nodes.
  cluster_endpoint_public_access       = true
  cluster_endpoint_public_access_cidrs = concat(var.api_allowed_cidrs, compact([var.hermes_api_cidr]))
  cluster_endpoint_private_access      = true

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

  # Off: this would also give cluster admin to whoever runs the plan. From CI that is the
  # read-only plan role; from Jay's Mac it is Jay, who has the entry above, and EKS allows one
  # entry per identity. Terraform needs no cluster API access in CI (bootstrap_k8s is false there).
  enable_cluster_creator_admin_permissions = false
}
