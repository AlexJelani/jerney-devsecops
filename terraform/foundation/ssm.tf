# Value is set once outside Terraform (aws ssm put-parameter --overwrite), so the
# Snyk token itself never enters a .tf file, a plan, or Terraform state as a managed value.
resource "aws_ssm_parameter" "snyk_token" {
  name        = "/devsecops/snyk-token"
  description = "Snyk API token, read by the shift-left CI workflow via GitHub OIDC (Phase 4)."
  type        = "SecureString"
  key_id      = aws_kms_key.eks_secrets.arn
  value       = "REPLACE_ME_VIA_CLI"

  lifecycle {
    ignore_changes = [value]
  }
}
