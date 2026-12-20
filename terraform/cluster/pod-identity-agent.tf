# EKS Pod Identity agent. The Pod Identity associations in pod-identity-ecr.tf do nothing
# without it. It runs as a DaemonSet and injects credentials into pods that match an association.

resource "aws_eks_addon" "pod_identity_agent" {
  cluster_name                = module.eks.cluster_name
  addon_name                  = "eks-pod-identity-agent"
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
}
