# =============================================================================
# TerraForge Blueprint: static-site
# Main Module - Thin Wrapper Around static-site Composite with DNS & Certs
# =============================================================================
#
# Architecture:
#   ┌──────────┐     ┌──────────────┐     ┌──────────┐
#   │ Route53   │────▶│  CloudFront  │────▶│    S3    │
#   │ (DNS)     │     │  (CDN)       │     │ (Origin) │
#   └──────────┘     └──────────────┘     └──────────┘
#        │                  │
#        │           ┌──────────────┐
#        └──────────▶│    ACM       │
#                    │ (TLS Cert)   │
#                    └──────────────┘
#
# Data flow:
#   1. Route53 resolves domain → CloudFront distribution
#   2. ACM provides TLS certificate to CloudFront
#   3. CloudFront serves cached content from S3 origin
#   4. S3 stores static website files (index.html, assets, etc.)
# =============================================================================

# -----------------------------------------------------------------------------
# Route53 Zone Lookup
# Finds the hosted zone for the domain to create DNS records.
# Only performed when a domain and zone name are configured.
# -----------------------------------------------------------------------------
data "aws_route53_zone" "this" {
  count = local.has_zone ? 1 : 0

  name         = var.blueprint_config.domain.zone_name
  private_zone = false
}

# -----------------------------------------------------------------------------
# ACM Certificate
# Creates and validates a TLS certificate for the custom domain.
# Certificate must be in us-east-1 for CloudFront (handled by provider alias).
# Only created when a domain is configured and no existing cert ARN is provided.
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "this" {
  count = local.create_certificate ? 1 : 0

  domain_name       = var.blueprint_config.domain.name
  validation_method = "DNS"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-cert"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# DNS validation records for the ACM certificate
resource "aws_route53_record" "cert_validation" {
  for_each = local.create_certificate && local.has_zone ? {
    for dvo in aws_acm_certificate.this[0].domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  } : {}

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = data.aws_route53_zone.this[0].zone_id
}

# Wait for certificate validation to complete
resource "aws_acm_certificate_validation" "this" {
  count = local.create_certificate && local.has_zone ? 1 : 0

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}

# -----------------------------------------------------------------------------
# Static Site Composite
# Core S3 + CloudFront deployment for the static website.
# Receives the validated certificate ARN for HTTPS support.
# -----------------------------------------------------------------------------
module "static_site" {
  source = "../../composites/static-site"

  # Wait for certificate validation before creating the distribution
  depends_on = [aws_acm_certificate_validation.this]

  context = var.context

  site_config = {
    bucket_name     = "${local.name_prefix}-site"
    index_document  = var.blueprint_config.index_document
    error_document  = var.blueprint_config.error_document
    force_destroy   = var.feature_flags.force_destroy_bucket

    versioning_enabled = local.versioning_enabled

    cors = var.blueprint_config.cors
  }

  cloudfront_config = {
    domain_name     = try(var.blueprint_config.domain.name, "")
    certificate_arn = local.certificate_arn
    price_class     = local.cdn_price_class

    min_ttl     = try(var.blueprint_config.cdn.min_ttl, 0)
    default_ttl = try(var.blueprint_config.cdn.default_ttl, 86400)
    max_ttl     = try(var.blueprint_config.cdn.max_ttl, 31536000)
    compress    = try(var.blueprint_config.cdn.compress, true)

    viewer_protocol_policy = try(var.blueprint_config.cdn.viewer_protocol, "redirect-to-https")
    geo_restrictions       = try(var.blueprint_config.cdn.geo_restrictions, [])
    custom_error_responses = local.all_error_responses
    custom_headers         = try(var.blueprint_config.cdn.custom_headers, {})

    enable_waf = var.feature_flags.enable_waf
  }
}

# -----------------------------------------------------------------------------
# Route53 Alias Record
# Points the custom domain to the CloudFront distribution.
# Only created when domain, zone, and create_dns_records are configured.
# -----------------------------------------------------------------------------
resource "aws_route53_record" "site" {
  count = local.create_dns_records ? 1 : 0

  zone_id = data.aws_route53_zone.this[0].zone_id
  name    = var.blueprint_config.domain.name
  type    = "A"

  alias {
    name                   = module.static_site.cloudfront_domain_name
    zone_id                = module.static_site.cloudfront_hosted_zone_id
    evaluate_target_health = false
  }
}

# IPv6 AAAA record for the same alias
resource "aws_route53_record" "site_ipv6" {
  count = local.create_dns_records ? 1 : 0

  zone_id = data.aws_route53_zone.this[0].zone_id
  name    = var.blueprint_config.domain.name
  type    = "AAAA"

  alias {
    name                   = module.static_site.cloudfront_domain_name
    zone_id                = module.static_site.cloudfront_hosted_zone_id
    evaluate_target_health = false
  }
}
