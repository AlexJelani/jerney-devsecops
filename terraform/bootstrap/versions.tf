terraform {
  required_version = ">= 1.9.0"

  # Deliberately no remote backend: this config creates the S3 bucket and DynamoDB
  # table that the "foundation" and "cluster" backends will use, so it can't depend
  # on either existing yet. Applied once, locally, with Jay's own AWS session. Keep
  # its state file (terraform.tfstate) out of the repo and back it up somewhere safe
  # after applying - it's the only record of the state bucket/table.

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Workspace = "bootstrap"
    }
  }
}
