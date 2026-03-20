# =============================================================================
# TerraForge Composite Module: cloudfront-distribution
#
# Creates a CloudFront distribution with multiple origins, WAF integration,
# optional ACM certificate, and Route53 DNS records.
#
# LocalStack Compatibility:
#   - CloudFront: Supported in LocalStack Pro
#   - WAF v2: Supported in LocalStack Pro
#   - ACM: Supported in LocalStack Pro
#   - Route53: Fully supported
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------
data "aws_caller_identity" "current" {}

# -----------------------------------------------------------------------------
# S3 Bucket for CloudFront Logs (optional)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "logs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket        = "${local.name_prefix}-cf-logs"
  force_destroy = true

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-cf-logs"
  })
}

resource "aws_s3_bucket_ownership_controls" "logs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id

  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "logs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id
  acl    = "log-delivery-write"

  depends_on = [aws_s3_bucket_ownership_controls.logs]
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_logging ? 1 : 0

  bucket = aws_s3_bucket.logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# -----------------------------------------------------------------------------
# ACM Certificate (optional, for custom domains)
# Only created if enable_custom_certificate is true and no existing cert ARN
# is provided.
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_custom_certificate && local.has_custom_domain && var.cdn_config.acm_certificate_arn == "" ? 1 : 0

  domain_name               = var.cdn_config.domain_aliases[0]
  subject_alternative_names = length(var.cdn_config.domain_aliases) > 1 ? slice(var.cdn_config.domain_aliases, 1, length(var.cdn_config.domain_aliases)) : []
  validation_method         = "DNS"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-cf-cert"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = var.feature_flags.enabled && var.feature_flags.enable_custom_certificate && local.has_custom_domain && var.cdn_config.acm_certificate_arn == "" && var.cdn_config.hosted_zone_id != "" ? {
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
  zone_id         = var.cdn_config.hosted_zone_id
}

resource "aws_acm_certificate_validation" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_custom_certificate && local.has_custom_domain && var.cdn_config.acm_certificate_arn == "" && var.cdn_config.hosted_zone_id != "" ? 1 : 0

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}

# -----------------------------------------------------------------------------
# WAF Web ACL (optional)
# Basic rate-limiting protection for the CloudFront distribution.
# -----------------------------------------------------------------------------
resource "aws_wafv2_web_acl" "this" {
  count = var.feature_flags.enabled && var.cdn_config.enable_waf ? 1 : 0

  name        = "${local.name_prefix}-cf-waf"
  description = "WAF Web ACL for CloudFront distribution ${local.name_prefix}"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  # Rate limiting rule
  rule {
    name     = "rate-limit"
    priority = 1

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.feature_flags.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name_prefix}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  # AWS Managed Rules - Common Rule Set
  rule {
    name     = "aws-managed-common"
    priority = 2

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name_prefix}-common-rules"
      sampled_requests_enabled   = true
    }
  }

  # AWS Managed Rules - Known Bad Inputs
  rule {
    name     = "aws-managed-bad-inputs"
    priority = 3

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name_prefix}-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name_prefix}-waf"
    sampled_requests_enabled   = true
  }

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# CloudFront Distribution
# -----------------------------------------------------------------------------
locals {
  # Determine the certificate ARN to use
  certificate_arn = var.cdn_config.acm_certificate_arn != "" ? var.cdn_config.acm_certificate_arn : (
    var.feature_flags.enable_custom_certificate && local.has_custom_domain ? aws_acm_certificate.this[0].arn : null
  )

  # Default cache behavior - use first origin if not specified
  default_target_origin = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.target_origin_id : var.cdn_config.origins[0].origin_id
}

resource "aws_cloudfront_distribution" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  enabled             = true
  is_ipv6_enabled     = var.feature_flags.enable_ipv6
  comment             = "CloudFront distribution for ${local.name_prefix}"
  price_class         = var.cdn_config.price_class
  default_root_object = var.feature_flags.default_root_object != "" ? var.feature_flags.default_root_object : null
  aliases             = local.has_custom_domain ? var.cdn_config.domain_aliases : []
  web_acl_id          = var.cdn_config.enable_waf ? aws_wafv2_web_acl.this[0].arn : null

  # Dynamic origins
  dynamic "origin" {
    for_each = local.origins_map
    content {
      domain_name = origin.value.domain_name
      origin_id   = origin.value.origin_id
      origin_path = origin.value.origin_path != "" ? origin.value.origin_path : null

      dynamic "s3_origin_config" {
        for_each = origin.value.origin_type == "s3" ? [1] : []
        content {
          origin_access_identity = origin.value.s3_origin_access_identity
        }
      }

      dynamic "custom_origin_config" {
        for_each = origin.value.origin_type == "custom" ? [1] : []
        content {
          http_port              = origin.value.http_port
          https_port             = origin.value.https_port
          origin_protocol_policy = origin.value.origin_protocol
          origin_ssl_protocols   = origin.value.origin_ssl_protocols
        }
      }

      dynamic "custom_header" {
        for_each = origin.value.custom_headers
        content {
          name  = custom_header.value.name
          value = custom_header.value.value
        }
      }
    }
  }

  # Default cache behavior
  default_cache_behavior {
    target_origin_id       = local.default_target_origin
    viewer_protocol_policy = var.cdn_config.viewer_protocol_policy
    compress               = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.compress : true
    allowed_methods        = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.allowed_methods : ["GET", "HEAD", "OPTIONS"]
    cached_methods         = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.cached_methods : ["GET", "HEAD"]
    min_ttl                = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.min_ttl : 0
    default_ttl            = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.default_ttl : 3600
    max_ttl                = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.max_ttl : 86400

    forwarded_values {
      query_string = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.forward_query_string : false
      headers      = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.forward_headers : []

      cookies {
        forward = var.cdn_config.default_cache_behavior != null ? var.cdn_config.default_cache_behavior.forward_cookies : "none"
      }
    }
  }

  # Custom error responses
  dynamic "custom_error_response" {
    for_each = local.error_responses_map
    content {
      error_code            = custom_error_response.value.error_code
      response_code         = custom_error_response.value.response_code
      response_page_path    = custom_error_response.value.response_page_path
      error_caching_min_ttl = custom_error_response.value.error_caching_min_ttl
    }
  }

  # Logging
  dynamic "logging_config" {
    for_each = var.feature_flags.enable_logging ? [1] : []
    content {
      bucket          = aws_s3_bucket.logs[0].bucket_domain_name
      include_cookies = false
      prefix          = "cloudfront/"
    }
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn            = local.has_custom_domain ? local.certificate_arn : null
    ssl_support_method             = local.has_custom_domain ? "sni-only" : null
    minimum_protocol_version       = local.has_custom_domain ? "TLSv1.2_2021" : null
    cloudfront_default_certificate = local.has_custom_domain ? false : true
  }

  tags = local.common_tags

  depends_on = [aws_acm_certificate_validation.this]
}

# -----------------------------------------------------------------------------
# Route53 Records (optional, for custom domains)
# -----------------------------------------------------------------------------
resource "aws_route53_record" "this" {
  for_each = var.feature_flags.enabled && local.has_custom_domain && var.cdn_config.hosted_zone_id != "" ? toset(var.cdn_config.domain_aliases) : toset([])

  zone_id = var.cdn_config.hosted_zone_id
  name    = each.value
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.this[0].domain_name
    zone_id                = aws_cloudfront_distribution.this[0].hosted_zone_id
    evaluate_target_health = false
  }
}
