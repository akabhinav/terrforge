# =============================================================================
# TerraForge Composite Module: s3-data-lake
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/s3-data-lake"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  bucket_name = coalesce(var.datalake_config.bucket_name, "${local.name_prefix}-datalake")

  # Build lifecycle rules map for for_each
  lifecycle_rules_map = { for idx, rule in var.datalake_config.lifecycle_rules : rule.id => rule }
}
