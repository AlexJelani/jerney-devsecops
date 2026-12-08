provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Workspace = "cluster"
    }
  }
}

# Reads the foundation workspace's outputs (KMS key, role ARNs) without a stored key:
# this also runs under HCP Terraform, so it authenticates with the org's own session.
data "terraform_remote_state" "foundation" {
  backend = "remote"

  config = {
    organization = var.hcp_organization
    workspaces = {
      name = "jerney-foundation"
    }
  }
}
