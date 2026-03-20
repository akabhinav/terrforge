# =============================================================================
# TerraForge Blueprint: static-site
# Local Values - Size Profile Resolution, Naming, Tag Aggregation
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Naming
  # ---------------------------------------------------------------------------
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  # ---------------------------------------------------------------------------
  # Tag aggregation
  # ---------------------------------------------------------------------------
  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"      = "terrforge/blueprints/static-site"
      "terraform:managed"     = "true"
      "terrforge:namespace"   = var.context.namespace
      "terrforge:env"         = var.context.environment
      "terrforge:name"        = var.context.name
      "terrforge:blueprint"   = "static-site"
      "terrforge:size-profile" = var.resolved_sizes.profile
    }
  )

  # ---------------------------------------------------------------------------
  # Size profile resolution
  # ---------------------------------------------------------------------------
  cdn_price_class    = coalesce(try(var.blueprint_config.cdn.price_class, null), var.resolved_sizes.cdn.price_class, "PriceClass_100")
  versioning_enabled = var.resolved_sizes.s3.versioning_enabled

  # ---------------------------------------------------------------------------
  # Domain configuration
  # ---------------------------------------------------------------------------
  has_domain         = try(var.blueprint_config.domain.name, "") != ""
  has_zone           = try(var.blueprint_config.domain.zone_name, "") != ""
  create_certificate = local.has_domain && try(var.blueprint_config.domain.create_certificate, true) && try(var.blueprint_config.domain.certificate_arn, "") == ""
  certificate_arn    = local.create_certificate ? aws_acm_certificate.this[0].arn : try(var.blueprint_config.domain.certificate_arn, "")
  create_dns_records = local.has_domain && local.has_zone && try(var.blueprint_config.domain.create_dns_records, true)

  # ---------------------------------------------------------------------------
  # SPA mode - custom error response to redirect 404s to index.html
  # ---------------------------------------------------------------------------
  spa_error_responses = var.blueprint_config.spa_mode ? [
    {
      error_code            = 404
      response_code         = 200
      response_page_path    = "/${var.blueprint_config.index_document}"
      error_caching_min_ttl = 300
    },
    {
      error_code            = 403
      response_code         = 200
      response_page_path    = "/${var.blueprint_config.index_document}"
      error_caching_min_ttl = 300
    }
  ] : []

  # Merge SPA error responses with any explicit custom error responses
  all_error_responses = concat(
    local.spa_error_responses,
    try(var.blueprint_config.cdn.custom_error_responses, [])
  )

  # ---------------------------------------------------------------------------
  # Environment-aware defaults
  # ---------------------------------------------------------------------------
  is_production = var.context.environment == "prod"
}
