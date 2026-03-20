# =============================================================================
# TerraForge Composite Module: s3-data-lake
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
# Data Lake Configuration
# -----------------------------------------------------------------------------
variable "datalake_config" {
  description = "Configuration for the S3 data lake bucket."
  type = object({
    bucket_name        = optional(string, "")
    enable_versioning  = optional(bool, true)
    lifecycle_rules = optional(list(object({
      id                          = string
      prefix                      = optional(string, "")
      enabled                     = optional(bool, true)
      transition_ia_days          = optional(number, 30)
      transition_glacier_days     = optional(number, 90)
      transition_deep_archive_days = optional(number, 180)
      expiration_days             = optional(number, 0)
      noncurrent_expiration_days  = optional(number, 90)
    })), [
      {
        id                          = "default-lifecycle"
        prefix                      = ""
        enabled                     = true
        transition_ia_days          = 30
        transition_glacier_days     = 90
        transition_deep_archive_days = 180
        expiration_days             = 0
        noncurrent_expiration_days  = 90
      }
    ])
    enable_replication = optional(bool, false)
    replica_region     = optional(string, "")
    enable_inventory   = optional(bool, false)
    encryption_type    = optional(string, "aws:kms")
  })

  validation {
    condition     = contains(["aws:kms", "AES256"], var.datalake_config.encryption_type)
    error_message = "datalake_config.encryption_type must be either 'aws:kms' or 'AES256'."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled           = optional(bool, true)
    force_destroy     = optional(bool, false)
    enable_logging    = optional(bool, true)
    block_public_access = optional(bool, true)
  })
  default = {}
}
