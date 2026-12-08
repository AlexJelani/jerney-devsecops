output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  value     = module.eks.cluster_certificate_authority_data
  sensitive = true
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnet_ids" {
  value = module.vpc.private_subnets
}

output "bastion_instance_id" {
  description = "Target for `aws ssm start-session`."
  value       = aws_instance.bastion.id
}

output "kubectl_tunnel_command" {
  description = "Run this, then point kubectl at https://127.0.0.1:8443 (see terraform/README.md)."
  value       = <<-EOT
    aws ssm start-session --profile dev \
      --target ${aws_instance.bastion.id} \
      --document-name AWS-StartPortForwardingSessionToRemoteHost \
      --parameters '{"host":["${replace(module.eks.cluster_endpoint, "https://", "")}"],"portNumber":["443"],"localPortNumber":["8443"]}'
  EOT
}
