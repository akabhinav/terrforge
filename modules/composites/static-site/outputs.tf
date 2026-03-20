# =============================================================================
# TerraForge Composite Module: static-site
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    bucket_id                = aws_s3_bucket.this[0].id
    cloudfront_distribution_id = var.site_config.enable_cdn ? aws_cloudfront_distribution.this[0].id : null
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    bucket_arn                = aws_s3_bucket.this[0].arn
    cloudfront_distribution_arn = var.site_config.enable_cdn ? aws_cloudfront_distribution.this[0].arn : null
    acm_certificate_arn       = var.site_config.enable_cdn && var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? aws_acm_certificate.this[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    website_url          = local.website_url
    s3_website_endpoint  = aws_s3_bucket_website_configuration.this[0].website_endpoint
    cloudfront_domain    = var.site_config.enable_cdn ? aws_cloudfront_distribution.this[0].domain_name : null
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module      = "terrforge/composites/static-site"
    version     = "1.0.0"
    enabled     = var.feature_flags.enabled
    cdn_enabled = var.feature_flags.enabled ? var.site_config.enable_cdn : false
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "bucket_name" {
  description = "The name of the S3 bucket."
  value       = var.feature_flags.enabled ? aws_s3_bucket.this[0].id : null
}

output "bucket_arn" {
  description = "The ARN of the S3 bucket."
  value       = var.feature_flags.enabled ? aws_s3_bucket.this[0].arn : null
}

output "cloudfront_domain_name" {
  description = "The domain name of the CloudFront distribution."
  value       = var.feature_flags.enabled && var.site_config.enable_cdn ? aws_cloudfront_distribution.this[0].domain_name : null
}

output "cloudfront_distribution_id" {
  description = "The ID of the CloudFront distribution."
  value       = var.feature_flags.enabled && var.site_config.enable_cdn ? aws_cloudfront_distribution.this[0].id : null
}

output "website_url" {
  description = "The URL of the static website."
  value       = var.feature_flags.enabled ? local.website_url : null
}
