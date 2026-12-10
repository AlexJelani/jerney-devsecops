output "state_bucket_name" {
  description = "Paste this into the backend \"s3\" block of foundation/versions.tf and cluster/versions.tf."
  value       = aws_s3_bucket.terraform_state.bucket
}

output "lock_table_name" {
  description = "DynamoDB table name for the backend \"s3\" block's dynamodb_table setting."
  value       = aws_dynamodb_table.terraform_locks.name
}

output "state_kms_key_arn" {
  description = "KMS key encrypting the state bucket. Needed by any role that must read/write state directly (bootstrap and Terraform runners both need kms:Decrypt/Encrypt/GenerateDataKey on this key)."
  value       = aws_kms_key.terraform_state.arn
}
