output "github_actions_role_arn" {
  description = "Role GitHub Actions assumes via OIDC. Used in Phase 4's workflow."
  value       = aws_iam_role.github_actions.arn
}

output "hcp_terraform_role_arn" {
  description = "Role HCP Terraform assumes via OIDC. Set as TFC_AWS_RUN_ROLE_ARN on each workspace."
  value       = aws_iam_role.hcp_terraform.arn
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
  description = "SSM parameter ARN for the Snyk token. Set its real value out of band."
  value       = aws_ssm_parameter.snyk_token.arn
}
