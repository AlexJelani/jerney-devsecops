module "vpc" {
  source = "terraform-aws-modules/vpc/aws"
  # Pinned to the exact resolved version by terraform/cluster/.terraform.lock.hcl
  # after the first `terraform init`, the same way package managers pin via a lockfile.
  version = "~> 5.8"

  name = "${var.project}-${var.cluster_name}"
  cidr = var.vpc_cidr

  azs             = var.availability_zones
  public_subnets  = [for i, az in var.availability_zones : cidrsubnet(var.vpc_cidr, 4, i)]
  private_subnets = [for i, az in var.availability_zones : cidrsubnet(var.vpc_cidr, 4, i + 4)]

  # One NAT gateway, not one per AZ: ~$1.10/day instead of ~$2.20/day, acceptable for
  # a dev cluster that only runs a few hours at a time.
  enable_nat_gateway     = true
  single_nat_gateway     = true
  one_nat_gateway_per_az = false

  enable_dns_hostnames = true
  enable_dns_support   = true

  public_subnet_tags = {
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}
