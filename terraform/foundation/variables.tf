variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Short name used as a prefix for resource names and tags."
  type        = string
  default     = "jerney"
}

variable "github_repo" {
  description = "GitHub repo allowed to assume the CI role, as \"owner/name\"."
  type        = string
  default     = "AlexJelani/jerney-devsecops"
}

variable "hcp_organization" {
  description = "HCP Terraform organization name."
  type        = string
  default     = "alexander-tech-inc"
}
