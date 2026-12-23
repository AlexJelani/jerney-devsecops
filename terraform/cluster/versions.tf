terraform {
  required_version = ">= 1.10.0"

  # State lives in this account's S3 bucket (terraform/state-backend), locked with an S3
  # lock file. HCP Terraform was dropped after its December 2026 security incident.
  backend "s3" {
    bucket       = "jerney-devsecops-tfstate"
    key          = "cluster/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    # Encryption: the bucket default (SSE-KMS, dedicated key). See terraform/state-backend.
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    # Argo CD and its app set are installed from here (argocd.tf). Both providers reach the
    # cluster API, so they only work from an address on the endpoint allowlist.
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.36"
    }
  }
}
