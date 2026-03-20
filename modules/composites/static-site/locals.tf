# =============================================================================
# TerraForge Composite Module: static-site
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/static-site"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  bucket_name = coalesce(var.site_config.domain_name, "${local.name_prefix}-site")

  # Determine the website URL based on configuration
  website_url = var.site_config.enable_cdn ? (
    var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? (
      "https://${var.site_config.domain_name}"
    ) : "https://${aws_cloudfront_distribution.this[0].domain_name}"
  ) : "http://${aws_s3_bucket_website_configuration.this[0].website_endpoint}"
}
