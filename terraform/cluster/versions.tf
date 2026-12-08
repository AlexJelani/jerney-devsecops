terraform {
  required_version = ">= 1.9.0"

  cloud {
    organization = "alexander-tech-inc"

    workspaces {
      name = "jerney-cluster"
    }
  }

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.76"
    }
  }
}
