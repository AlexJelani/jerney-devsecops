output "github_actions_role_arn" {
  description = "Role GitHub Actions assumes via OIDC. Used in Phase 4's workflow."
  value       = aws_iam_role.github_actions.arn
}

output "terraform_plan_role_arn" {
  description = "Read-only role the Terraform workflow assumes for plans. Store as the GitHub secret TF_PLAN_ROLE_ARN."
  value       = aws_iam_role.terraform_plan.arn
}

output "terraform_apply_role_arn" {
  description = "Role the Terraform workflow assumes for applies, only from the terraform-apply environment. Store as the GitHub secret TF_APPLY_ROLE_ARN."
  value       = aws_iam_role.terraform_apply.arn
}

output "github_actions_tf_plan_role_arn" {
  description = "Role the Terraform plan job assumes via OIDC. Set as repo variable AWS_TF_PLAN_ROLE_ARN."
  value       = aws_iam_role.github_actions_tf_plan.arn
}

output "github_actions_tf_apply_role_arn" {
  description = "Role the Terraform apply job assumes via OIDC (only inside the terraform-apply GitHub Environment). Set as repo variable AWS_TF_APPLY_ROLE_ARN."
  value       = aws_iam_role.github_actions_tf_apply.arn
}

output "ecr_repository_urls" {
  description = "Repository URL by service name."
  value       = { for k, v in aws_ecr_repository.app : k => v.repository_url }
}

output "eks_secrets_kms_key_arn" {
  description = "KMS key used for EKS Secrets envelope encryption, read by the cluster workspace."
  value       = aws_kms_key.eks_secrets.arn
}

output "snyk_token_parameter_arn" {
  description = "SSM parameter ARN for the Snyk token. The parameter itself is managed outside Terraform (see ssm.tf)."
  value       = local.snyk_token_parameter_arn
}
