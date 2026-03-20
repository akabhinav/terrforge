# =============================================================================
# TerraForge Composite Module: cloudfront-distribution
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/cloudfront-distribution"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  # Build origins map for for_each
  origins_map = { for origin in var.cdn_config.origins : origin.origin_id => origin }

  # Build custom error responses map
  error_responses_map = { for idx, resp in var.cdn_config.custom_error_responses : tostring(resp.error_code) => resp }

  # Determine if custom domain is configured
  has_custom_domain = length(var.cdn_config.domain_aliases) > 0
}
