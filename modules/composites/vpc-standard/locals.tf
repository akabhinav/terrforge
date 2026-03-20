# =============================================================================
# TerraForge Composite Module: vpc-standard
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  # Naming convention: {namespace}-{environment}-{name}-{component}
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  # Standard tags applied to all resources
  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/vpc-standard"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  # Determine the number of NAT gateways based on configuration
  # single_nat_gateway = true  -> 1 NAT gateway for all AZs (cost-effective, not HA)
  # single_nat_gateway = false -> 1 NAT gateway per AZ (highly available)
  nat_gateway_count = var.vpc_config.enable_nat_gateway ? (
    var.vpc_config.single_nat_gateway ? 1 : length(var.vpc_config.azs)
  ) : 0

  # AZ count for iteration
  az_count = length(var.vpc_config.azs)
}
