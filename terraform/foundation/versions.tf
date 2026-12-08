terraform {
  required_version = ">= 1.9.0"

  cloud {
    organization = "alexander-tech-inc"

    workspaces {
      name = "jerney-foundation"
    }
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
