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

variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
  default     = "jerney-dev"
}

variable "hcp_organization" {
  description = "HCP Terraform organization name, for reading the foundation workspace's state."
  type        = string
  default     = "alexander-tech-inc"
}

variable "vpc_cidr" {
  description = "CIDR for the cluster VPC."
  type        = string
  default     = "10.42.0.0/16"
}

variable "availability_zones" {
  description = "Two AZs: enough for EKS, kept to one NAT gateway to hold the cost down."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "jay_iam_principal_arn" {
  description = <<-EOT
    ARN of the IAM principal granted cluster-admin EKS access, e.g. the Identity
    Center permission set role:
    arn:aws:iam::<account-id>:role/aws-reserved/sso.amazonaws.com/<region>/AWSReservedSSO_AdministratorAccess_<suffix>
    Find it with: aws iam list-roles --query "Roles[?contains(RoleName,'AdministratorAccess')].Arn"
    Set as a workspace variable in HCP Terraform; not committed with a real value.
  EOT
  type        = string
}
