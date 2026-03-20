# =============================================================================
# TerraForge Blueprint: static-site
# Blueprint-Level Input Variables
# =============================================================================
# This blueprint wraps the static-site composite with addon support,
# Route53 zone lookup, and ACM certificate validation.
# =============================================================================

# -----------------------------------------------------------------------------
# Context
# -----------------------------------------------------------------------------
variable "context" {
  description = "TerraForge context object containing namespace, environment, name, and tags"
  type = object({
    namespace   = string
    environment = string
    name        = string
    tags        = optional(map(string), {})
    region      = optional(string, "us-east-1")
  })

  validation {
    condition     = contains(["dev", "staging", "prod", "sandbox"], var.context.environment)
    error_message = "Environment must be one of: dev, staging, prod, sandbox."
  }
}

# -----------------------------------------------------------------------------
# Blueprint Configuration
# -----------------------------------------------------------------------------
variable "blueprint_config" {
  description = "Blueprint-level configuration for the static site"
  type = object({
    # Domain and DNS configuration
    domain = optional(object({
      name               = optional(string, "")   # e.g., "www.example.com"
      zone_name          = optional(string, "")   # e.g., "example.com" - for Route53 lookup
      create_certificate = optional(bool, true)   # Auto-create ACM certificate
      certificate_arn    = optional(string, "")   # Use existing certificate
      create_dns_records = optional(bool, true)   # Create Route53 alias records
    }), {})

    # S3 website configuration
    index_document = optional(string, "index.html")
    error_document = optional(string, "error.html")

    # SPA (Single Page Application) support
    spa_mode = optional(bool, false) # Redirect all 404s to index.html

    # CDN configuration
    cdn = optional(object({
      price_class         = optional(string, null) # null = use size profile
      min_ttl             = optional(number, 0)
      default_ttl         = optional(number, 86400)    # 24 hours
      max_ttl             = optional(number, 31536000)  # 365 days
      compress            = optional(bool, true)
      viewer_protocol     = optional(string, "redirect-to-https")
      geo_restrictions    = optional(list(string), [])  # Country codes to block
      custom_error_responses = optional(list(object({
        error_code         = number
        response_code      = number
        response_page_path = string
        error_caching_min_ttl = optional(number, 300)
      })), [])
      custom_headers = optional(map(string), {})
    }), {})

    # CORS configuration for the S3 bucket
    cors = optional(object({
      allowed_origins = optional(list(string), [])
      allowed_methods = optional(list(string), ["GET", "HEAD"])
      allowed_headers = optional(list(string), ["*"])
      max_age_seconds = optional(number, 3600)
    }), null)
  })
}

# -----------------------------------------------------------------------------
# Resolved Versions
# -----------------------------------------------------------------------------
variable "resolved_versions" {
  description = "Resolved dependency versions from the TerraForge channel resolver"
  type        = object({})
  default     = {}
}

# -----------------------------------------------------------------------------
# Resolved Sizes
# -----------------------------------------------------------------------------
variable "resolved_sizes" {
  description = "Resolved size profile values from the TerraForge size resolver"
  type = object({
    profile = optional(string, "small")
    cdn = optional(object({
      price_class = optional(string, "PriceClass_100")
    }), {})
    s3 = optional(object({
      versioning_enabled = optional(bool, false)
    }), {})
  })
  default = {}
}

# -----------------------------------------------------------------------------
# Addons
# -----------------------------------------------------------------------------
variable "enabled_addons" {
  description = "Map of addon names to their configuration"
  type = map(object({
    enabled = optional(bool, true)
    config  = optional(map(string), {})
  }))
  default = {}
}

# -----------------------------------------------------------------------------
# Feature Flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to toggle optional blueprint behaviors"
  type = object({
    enable_waf              = optional(bool, false)
    enable_access_logging   = optional(bool, false)
    enable_real_time_logs   = optional(bool, false)
    force_destroy_bucket    = optional(bool, false) # Allow bucket deletion with objects
  })
  default = {}
}
