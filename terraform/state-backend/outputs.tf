output "state_bucket_name" {
  description = "Terraform state bucket. Every root's backend block names it."
  value       = aws_s3_bucket.state.id
}

output "state_bucket_arn" {
  description = "Read by terraform/foundation to scope the CI plan/apply roles to this bucket."
  value       = aws_s3_bucket.state.arn
}

output "state_kms_key_arn" {
  description = "Key the state is encrypted with. The CI roles need Decrypt/GenerateDataKey on it."
  value       = aws_kms_key.state.arn
}

output "state_logs_bucket_arn" {
  description = "Access-log bucket for the state bucket. The CI apply role is denied tampering with it."
  value       = aws_s3_bucket.state_logs.arn
}
