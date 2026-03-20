# =============================================================================
# TerraForge Composite Module: cloudfront-distribution
# Input Variables
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract: context
# -----------------------------------------------------------------------------
variable "context" {
  description = "TerraForge context object for consistent naming and tagging."
  type = object({
    namespace   = string
    environment = string
    name        = string
    tags        = optional(map(string), {})
  })

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.context.namespace))
    error_message = "context.namespace must contain only lowercase alphanumeric characters and hyphens."
  }
}

# -----------------------------------------------------------------------------
# CloudFront CDN Configuration
# -----------------------------------------------------------------------------
variable "cdn_config" {
  description = "Configuration for the CloudFront distribution."
  type = object({
    origins = list(object({
      origin_id           = string
      domain_name         = string
      origin_path         = optional(string, "")
      origin_type         = optional(string, "custom")
      http_port           = optional(number, 80)
      https_port          = optional(number, 443)
      origin_protocol     = optional(string, "https-only")
      origin_ssl_protocols = optional(list(string), ["TLSv1.2"])
      s3_origin_access_identity = optional(string, "")
      custom_headers = optional(list(object({
        name  = string
        value = string
      })), [])
    }))
    default_cache_behavior = optional(object({
      target_origin_id       = string
      allowed_methods        = optional(list(string), ["GET", "HEAD", "OPTIONS"])
      cached_methods         = optional(list(string), ["GET", "HEAD"])
      compress               = optional(bool, true)
      default_ttl            = optional(number, 3600)
      max_ttl                = optional(number, 86400)
      min_ttl                = optional(number, 0)
      forward_query_string   = optional(bool, false)
      forward_cookies        = optional(string, "none")
      forward_headers        = optional(list(string), [])
    }), null)
    custom_error_responses = optional(list(object({
      error_code            = number
      response_code         = optional(number, null)
      response_page_path    = optional(string, null)
      error_caching_min_ttl = optional(number, 300)
    })), [])
    enable_waf              = optional(bool, false)
    domain_aliases          = optional(list(string), [])
    price_class             = optional(string, "PriceClass_100")
    viewer_protocol_policy  = optional(string, "redirect-to-https")
    hosted_zone_id          = optional(string, "")
    acm_certificate_arn     = optional(string, "")
  })

  validation {
    condition     = length(var.cdn_config.origins) > 0
    error_message = "At least one origin must be defined."
  }

  validation {
    condition = contains([
      "PriceClass_100", "PriceClass_200", "PriceClass_All"
    ], var.cdn_config.price_class)
    error_message = "cdn_config.price_class must be one of: PriceClass_100, PriceClass_200, PriceClass_All."
  }

  validation {
    condition = contains([
      "allow-all", "https-only", "redirect-to-https"
    ], var.cdn_config.viewer_protocol_policy)
    error_message = "cdn_config.viewer_protocol_policy must be one of: allow-all, https-only, redirect-to-https."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                = optional(bool, true)
    enable_ipv6            = optional(bool, true)
    enable_logging         = optional(bool, true)
    default_root_object    = optional(string, "")
    enable_custom_certificate = optional(bool, false)
    waf_rate_limit         = optional(number, 2000)
  })
  default = {}
}
