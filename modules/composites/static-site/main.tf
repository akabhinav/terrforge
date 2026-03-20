# =============================================================================
# TerraForge Composite Module: static-site
#
# Creates a static website hosted on S3 with optional CloudFront distribution,
# Route53 DNS, and ACM certificate.
#
# LocalStack Compatibility:
#   - S3: Fully supported
#   - CloudFront: Supported in LocalStack Pro
#   - Route53: Fully supported
#   - ACM: Supported in LocalStack Pro
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# S3 Bucket
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket        = local.bucket_name
  force_destroy = var.feature_flags.force_destroy

  tags = merge(local.common_tags, {
    Name = local.bucket_name
  })
}

# -----------------------------------------------------------------------------
# S3 Bucket Versioning
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_versioning" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  versioning_configuration {
    status = var.feature_flags.enable_versioning ? "Enabled" : "Suspended"
  }
}

# -----------------------------------------------------------------------------
# S3 Bucket Server-Side Encryption
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

# -----------------------------------------------------------------------------
# S3 Bucket Public Access Block
# All public access is blocked; CloudFront OAI is used for access.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_public_access_block" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# -----------------------------------------------------------------------------
# S3 Website Configuration
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_website_configuration" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  index_document {
    suffix = var.site_config.index_document
  }

  error_document {
    key = var.site_config.error_document
  }
}

# -----------------------------------------------------------------------------
# CloudFront Origin Access Identity
# -----------------------------------------------------------------------------
resource "aws_cloudfront_origin_access_identity" "this" {
  count = var.feature_flags.enabled && var.site_config.enable_cdn ? 1 : 0

  comment = "OAI for ${local.name_prefix} static site"
}

# -----------------------------------------------------------------------------
# S3 Bucket Policy for CloudFront OAI
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_policy" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  bucket = aws_s3_bucket.this[0].id

  policy = var.site_config.enable_cdn ? jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowCloudFrontOAI"
        Effect = "Allow"
        Principal = {
          AWS = aws_cloudfront_origin_access_identity.this[0].iam_arn
        }
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.this[0].arn}/*"
      }
    ]
  }) : jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowPublicRead"
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource  = "${aws_s3_bucket.this[0].arn}/*"
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.this]
}

# -----------------------------------------------------------------------------
# ACM Certificate (optional, for custom domain)
# -----------------------------------------------------------------------------
resource "aws_acm_certificate" "this" {
  count = var.feature_flags.enabled && var.site_config.enable_cdn && var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? 1 : 0

  domain_name       = var.site_config.domain_name
  validation_method = "DNS"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-cert"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = var.feature_flags.enabled && var.site_config.enable_cdn && var.site_config.enable_custom_domain && var.site_config.domain_name != "" && var.site_config.hosted_zone_id != "" ? {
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
  zone_id         = var.site_config.hosted_zone_id
}

resource "aws_acm_certificate_validation" "this" {
  count = var.feature_flags.enabled && var.site_config.enable_cdn && var.site_config.enable_custom_domain && var.site_config.domain_name != "" && var.site_config.hosted_zone_id != "" ? 1 : 0

  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [for record in aws_route53_record.cert_validation : record.fqdn]
}

# -----------------------------------------------------------------------------
# CloudFront Distribution
# -----------------------------------------------------------------------------
resource "aws_cloudfront_distribution" "this" {
  count = var.feature_flags.enabled && var.site_config.enable_cdn ? 1 : 0

  enabled             = true
  is_ipv6_enabled     = true
  default_root_object = var.feature_flags.default_root_object
  comment             = "CloudFront distribution for ${local.name_prefix} static site"
  price_class         = var.site_config.price_class

  aliases = var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? [var.site_config.domain_name] : []

  origin {
    domain_name = aws_s3_bucket.this[0].bucket_regional_domain_name
    origin_id   = "S3-${local.bucket_name}"

    s3_origin_config {
      origin_access_identity = aws_cloudfront_origin_access_identity.this[0].cloudfront_access_identity_path
    }
  }

  default_cache_behavior {
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    target_origin_id       = "S3-${local.bucket_name}"
    viewer_protocol_policy = "redirect-to-https"
    compress               = true

    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }

    min_ttl     = 0
    default_ttl = 3600
    max_ttl     = 86400
  }

  custom_error_response {
    error_code         = 403
    response_code      = 200
    response_page_path = "/${var.site_config.index_document}"
  }

  custom_error_response {
    error_code         = 404
    response_code      = 200
    response_page_path = "/${var.site_config.error_document}"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    # Use ACM cert if custom domain, otherwise use CloudFront default cert
    acm_certificate_arn      = var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? aws_acm_certificate.this[0].arn : null
    ssl_support_method       = var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? "sni-only" : null
    minimum_protocol_version = var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? "TLSv1.2_2021" : null
    cloudfront_default_certificate = var.site_config.enable_custom_domain && var.site_config.domain_name != "" ? false : true
  }

  tags = local.common_tags

  depends_on = [aws_acm_certificate_validation.this]
}

# -----------------------------------------------------------------------------
# Route53 Record (optional, for custom domain)
# -----------------------------------------------------------------------------
resource "aws_route53_record" "this" {
  count = var.feature_flags.enabled && var.site_config.enable_cdn && var.site_config.enable_custom_domain && var.site_config.domain_name != "" && var.site_config.hosted_zone_id != "" ? 1 : 0

  zone_id = var.site_config.hosted_zone_id
  name    = var.site_config.domain_name
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.this[0].domain_name
    zone_id                = aws_cloudfront_distribution.this[0].hosted_zone_id
    evaluate_target_health = false
  }
}
