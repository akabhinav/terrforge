# =============================================================================
# TerraForge Blueprint: static-site
# Aggregated Outputs
# =============================================================================

# -----------------------------------------------------------------------------
# Website URL
# -----------------------------------------------------------------------------
output "website_url" {
  description = "The website URL (custom domain if configured, otherwise CloudFront domain)"
  value       = local.has_domain ? "https://${var.blueprint_config.domain.name}" : "https://${module.static_site.cloudfront_domain_name}"
}

# -----------------------------------------------------------------------------
# CloudFront Outputs
# -----------------------------------------------------------------------------
output "cloudfront_distribution_id" {
  description = "The CloudFront distribution ID"
  value       = module.static_site.cloudfront_distribution_id
}

output "cloudfront_distribution_arn" {
  description = "The CloudFront distribution ARN"
  value       = module.static_site.cloudfront_distribution_arn
}

output "cloudfront_domain_name" {
  description = "The CloudFront distribution domain name"
  value       = module.static_site.cloudfront_domain_name
}

output "cloudfront_hosted_zone_id" {
  description = "The CloudFront hosted zone ID (for Route53 alias records)"
  value       = module.static_site.cloudfront_hosted_zone_id
}

# -----------------------------------------------------------------------------
# S3 Bucket Outputs
# -----------------------------------------------------------------------------
output "s3_bucket_name" {
  description = "The S3 bucket name for website content"
  value       = module.static_site.bucket_name
}

output "s3_bucket_arn" {
  description = "The S3 bucket ARN"
  value       = module.static_site.bucket_arn
}

output "s3_bucket_regional_domain_name" {
  description = "The S3 bucket regional domain name"
  value       = module.static_site.bucket_regional_domain_name
}

# -----------------------------------------------------------------------------
# DNS & Certificate Outputs
# -----------------------------------------------------------------------------
output "certificate_arn" {
  description = "The ACM certificate ARN (null if no custom domain)"
  value       = local.create_certificate ? aws_acm_certificate.this[0].arn : try(var.blueprint_config.domain.certificate_arn, null)
}

output "route53_zone_id" {
  description = "The Route53 hosted zone ID (null if no zone configured)"
  value       = local.has_zone ? data.aws_route53_zone.this[0].zone_id : null
}

output "dns_record_name" {
  description = "The DNS record name (null if no DNS records created)"
  value       = local.create_dns_records ? aws_route53_record.site[0].fqdn : null
}

# -----------------------------------------------------------------------------
# Addon Outputs
# -----------------------------------------------------------------------------
output "addon_outputs" {
  description = "Aggregated outputs from all enabled addons"
  value = {
    monitoring = try(module.addon_monitoring[0].outputs, null)
    alerting   = try(module.addon_alerting[0].outputs, null)
  }
}

# -----------------------------------------------------------------------------
# Blueprint Summary
# -----------------------------------------------------------------------------
output "blueprint_summary" {
  description = "Summary of the deployed blueprint configuration"
  value = {
    blueprint      = "static-site"
    size_profile   = var.resolved_sizes.profile
    custom_domain  = local.has_domain
    spa_mode       = var.blueprint_config.spa_mode
    waf_enabled    = var.feature_flags.enable_waf
    environment    = var.context.environment
    addons         = keys(var.enabled_addons)
  }
}
