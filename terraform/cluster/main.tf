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

# Reads the foundation root's outputs (KMS key ARN) from its state in the S3 state bucket.
data "terraform_remote_state" "foundation" {
  backend = "s3"

  config = {
    bucket = "jerney-devsecops-tfstate"
    key    = "foundation/terraform.tfstate"
    region = "us-east-1"
  }
}
