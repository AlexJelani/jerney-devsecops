terraform {
  # 1.10+ for S3-native state locking (use_lockfile), so no DynamoDB table is needed.
  required_version = ">= 1.10.0"

  # This root creates the bucket its own state lives in. First run only: apply with
  # local state, then migrate it into the bucket (see terraform/README.md, "Bootstrap").
  backend "s3" {
    bucket       = "jerney-devsecops-tfstate"
    key          = "state-backend/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    # No `encrypt`/`kms_key_id`: the bucket's default encryption (SSE-KMS with the key
    # below) applies to every object. Setting `encrypt = true` here would ask S3 for
    # SSE-S3 instead, which the bucket policy rejects.
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Workspace = "state-backend"
    }
  }
}
