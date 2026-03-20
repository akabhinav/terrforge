# =============================================================================
# TerraForge Composite Module: cloudfront-distribution
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    distribution_id = aws_cloudfront_distribution.this[0].id
    waf_acl_id      = var.cdn_config.enable_waf ? aws_wafv2_web_acl.this[0].id : null
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    distribution_arn = aws_cloudfront_distribution.this[0].arn
    waf_acl_arn      = var.cdn_config.enable_waf ? aws_wafv2_web_acl.this[0].arn : null
    certificate_arn  = var.feature_flags.enable_custom_certificate && local.has_custom_domain && var.cdn_config.acm_certificate_arn == "" ? aws_acm_certificate.this[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    domain_name = aws_cloudfront_distribution.this[0].domain_name
    url         = "https://${aws_cloudfront_distribution.this[0].domain_name}"
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module       = "terrforge/composites/cloudfront-distribution"
    version      = "1.0.0"
    enabled      = var.feature_flags.enabled
    waf_enabled  = var.feature_flags.enabled ? var.cdn_config.enable_waf : false
    origin_count = var.feature_flags.enabled ? length(var.cdn_config.origins) : 0
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "distribution_id" {
  description = "The ID of the CloudFront distribution."
  value       = var.feature_flags.enabled ? aws_cloudfront_distribution.this[0].id : null
}

output "distribution_arn" {
  description = "The ARN of the CloudFront distribution."
  value       = var.feature_flags.enabled ? aws_cloudfront_distribution.this[0].arn : null
}

output "domain_name" {
  description = "The domain name of the CloudFront distribution."
  value       = var.feature_flags.enabled ? aws_cloudfront_distribution.this[0].domain_name : null
}
