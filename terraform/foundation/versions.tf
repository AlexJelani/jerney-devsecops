terraform {
  required_version = ">= 1.9.0"

  # Moved off HCP Terraform (Dec 2026, after HashiCorp's own HCP Terraform environment
  # had a security incident) to a plain S3 backend. Values are intentionally not
  # literal here (bucket/table names aren't secret, but keeping them out of the
  # committed config means they only exist in one place - terraform/bootstrap's
  # outputs); pass them with `-backend-config` at init time. See terraform/README.md.
  backend "s3" {
    key     = "foundation/terraform.tfstate"
    region  = "us-east-1"
    encrypt = true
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
