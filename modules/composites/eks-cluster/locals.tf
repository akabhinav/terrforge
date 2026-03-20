# =============================================================================
# TerraForge Composite Module: eks-cluster
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/eks-cluster"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  cluster_name = coalesce(var.eks_config.cluster_name, "${local.name_prefix}-eks")

  # Build a map of node groups for for_each iteration
  node_groups_map = { for ng in var.eks_config.node_groups : ng.name => ng }

  # Default addons that are always installed
  default_addons = {
    vpc-cni    = { name = "vpc-cni" }
    coredns    = { name = "coredns" }
    kube-proxy = { name = "kube-proxy" }
  }

  # Optional addons based on configuration
  optional_addons = var.eks_config.enable_ebs_csi ? {
    aws-ebs-csi-driver = { name = "aws-ebs-csi-driver" }
  } : {}

  # Merge all addons
  all_addons = merge(local.default_addons, local.optional_addons)
}
