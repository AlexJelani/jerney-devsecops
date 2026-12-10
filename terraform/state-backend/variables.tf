variable "aws_region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Short name used as a prefix for resource names and tags."
  type        = string
  default     = "jerney"
}

variable "state_bucket_name" {
  description = "Name of the Terraform state bucket. Must match the `bucket` in every root's backend block."
  type        = string
  default     = "jerney-devsecops-tfstate"
}

variable "noncurrent_version_days" {
  description = "Days to keep old state versions (for rollback) before S3 expires them."
  type        = number
  default     = 90
}

variable "access_log_days" {
  description = "Days to keep S3 server access logs for the state bucket."
  type        = number
  default     = 365
}
