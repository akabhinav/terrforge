# =============================================================================
# TerraForge Composite Module: eks-cluster
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    cluster_id         = aws_eks_cluster.this[0].id
    cluster_sg_id      = aws_security_group.cluster[0].id
    node_sg_id         = aws_security_group.node[0].id
    node_group_ids     = { for k, v in aws_eks_node_group.this : k => v.id }
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    cluster_arn      = aws_eks_cluster.this[0].arn
    cluster_role_arn = aws_iam_role.cluster[0].arn
    node_role_arn    = aws_iam_role.node[0].arn
    oidc_provider_arn = var.eks_config.enable_irsa ? aws_iam_openid_connect_provider.cluster[0].arn : null
    node_group_arns  = { for k, v in aws_eks_node_group.this : k => v.arn }
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    cluster_endpoint = aws_eks_cluster.this[0].endpoint
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module             = "terrforge/composites/eks-cluster"
    version            = "1.0.0"
    enabled            = var.feature_flags.enabled
    cluster_name       = var.feature_flags.enabled ? local.cluster_name : null
    kubernetes_version = var.feature_flags.enabled ? var.eks_config.kubernetes_version : null
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "cluster_id" {
  description = "The ID of the EKS cluster."
  value       = var.feature_flags.enabled ? aws_eks_cluster.this[0].id : null
}

output "cluster_arn" {
  description = "The ARN of the EKS cluster."
  value       = var.feature_flags.enabled ? aws_eks_cluster.this[0].arn : null
}

output "cluster_endpoint" {
  description = "The endpoint URL for the EKS cluster API server."
  value       = var.feature_flags.enabled ? aws_eks_cluster.this[0].endpoint : null
}

output "cluster_certificate_authority" {
  description = "Base64-encoded certificate data for cluster API server authentication."
  value       = var.feature_flags.enabled ? aws_eks_cluster.this[0].certificate_authority[0].data : null
  sensitive   = true
}

output "oidc_provider_arn" {
  description = "The ARN of the OIDC provider for IRSA."
  value       = var.feature_flags.enabled && var.eks_config.enable_irsa ? aws_iam_openid_connect_provider.cluster[0].arn : null
}

output "node_group_arns" {
  description = "Map of node group names to their ARNs."
  value       = var.feature_flags.enabled ? { for k, v in aws_eks_node_group.this : k => v.arn } : {}
}
