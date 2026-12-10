terraform {
  required_version = ">= 1.10.0"

  # State lives in this account's S3 bucket (terraform/state-backend), locked with an S3
  # lock file. HCP Terraform was dropped after its December 2026 security incident.
  backend "s3" {
    bucket       = "jerney-devsecops-tfstate"
    key          = "foundation/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    # Encryption: the bucket default (SSE-KMS, dedicated key). See terraform/state-backend.
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}
