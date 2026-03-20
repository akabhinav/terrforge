# =============================================================================
# TerraForge Composite Module: static-site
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
# Static Site Configuration
# -----------------------------------------------------------------------------
variable "site_config" {
  description = "Configuration for the static website hosting."
  type = object({
    domain_name          = optional(string, "")
    hosted_zone_id       = optional(string, "")
    index_document       = optional(string, "index.html")
    error_document       = optional(string, "error.html")
    enable_cdn           = optional(bool, true)
    price_class          = optional(string, "PriceClass_100")
    enable_custom_domain = optional(bool, false)
  })

  validation {
    condition = contains([
      "PriceClass_100", "PriceClass_200", "PriceClass_All"
    ], var.site_config.price_class)
    error_message = "site_config.price_class must be one of: PriceClass_100, PriceClass_200, PriceClass_All."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled              = optional(bool, true)
    enable_logging       = optional(bool, true)
    force_destroy        = optional(bool, false)
    enable_versioning    = optional(bool, false)
    default_root_object  = optional(string, "index.html")
  })
  default = {}
}
