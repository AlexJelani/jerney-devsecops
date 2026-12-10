# The Snyk token SSM parameter is created and rotated outside Terraform:
#
#   aws ssm put-parameter --name /devsecops/snyk-token --type SecureString --overwrite \
#     --key-id alias/jerney-eks-secrets --value "$SNYK"
#
# It used to be an aws_ssm_parameter resource with ignore_changes on its value. That kept
# the token out of .tf files, but not out of state: every refresh reads a SecureString
# parameter back with decryption and stores the plaintext in the state file. With state
# now in S3 and a read-only CI plan role reading it, the parameter leaves Terraform
# entirely. Terraform only needs its ARN, to let the GitHub Actions role read it.
locals {
  snyk_token_parameter_name = "/devsecops/snyk-token"
  snyk_token_parameter_arn  = "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter${local.snyk_token_parameter_name}"
}

# Drop it from state without deleting the parameter in AWS. Safe to delete this block
# once the migration has been applied.
removed {
  from = aws_ssm_parameter.snyk_token

  lifecycle {
    destroy = false
  }
}
