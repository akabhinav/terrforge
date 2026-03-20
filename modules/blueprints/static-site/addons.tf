# =============================================================================
# TerraForge Blueprint: static-site
# Addon Integration - Conditionally Enabled Feature Modules
# =============================================================================

# -----------------------------------------------------------------------------
# Addon: Monitoring
# CloudWatch dashboards for CloudFront request metrics, error rates, and
# S3 bucket storage metrics.
# -----------------------------------------------------------------------------
module "addon_monitoring" {
  source = "../../composites/addon-monitoring"
  count  = lookup(var.enabled_addons, "monitoring", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    cloudfront_distribution_id = module.static_site.cloudfront_distribution_id
    s3_bucket_name             = module.static_site.bucket_name
  }

  config = try(var.enabled_addons["monitoring"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Alerting
# SNS alerts for high error rates, elevated 5xx responses, and unusual
# traffic patterns on the CloudFront distribution.
# -----------------------------------------------------------------------------
module "addon_alerting" {
  source = "../../composites/addon-alerting"
  count  = lookup(var.enabled_addons, "alerting", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    cloudfront_distribution_id = module.static_site.cloudfront_distribution_id
    s3_bucket_name             = module.static_site.bucket_name
  }

  config = try(var.enabled_addons["alerting"].config, {})
}
