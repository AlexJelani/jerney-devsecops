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

variable "github_oidc_sub_prefix" {
  description = <<-EOT
    Repo part of the GitHub OIDC "sub" claim. This repo uses GitHub's immutable subject
    format, which carries the owner and repo IDs as well as the names, so a renamed or
    re-created repo with the same name can't assume the role. Check it with:
    gh api repos/<owner>/<repo>/actions/oidc/customization/sub (sub_claim_prefix).
  EOT
  type        = string
  default     = "repo:AlexJelani@94719282/jerney-devsecops@1484618161"
}

variable "state_bucket_name" {
  description = "This account's Terraform state bucket (terraform/state-backend). S3 names are global, so each account has its own."
  type        = string
  default     = "jerney-devsecops-tfstate"
}

variable "apply_environment" {
  description = "GitHub environment whose jobs may assume the apply role: terraform-apply (dev) or terraform-apply-prod (prod)."
  type        = string
  default     = "terraform-apply"
}
