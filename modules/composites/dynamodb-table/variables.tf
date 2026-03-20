# =============================================================================
# TerraForge Composite Module: dynamodb-table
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
# DynamoDB Configuration
# -----------------------------------------------------------------------------
variable "dynamodb_config" {
  description = "Configuration for the DynamoDB table."
  type = object({
    table_name         = optional(string, "")
    hash_key           = string
    hash_key_type      = optional(string, "S")
    range_key          = optional(string, "")
    range_key_type     = optional(string, "S")
    billing_mode       = optional(string, "PAY_PER_REQUEST")
    read_capacity      = optional(number, 5)
    write_capacity     = optional(number, 5)
    enable_autoscaling = optional(bool, false)
    autoscaling_min_read  = optional(number, 5)
    autoscaling_max_read  = optional(number, 100)
    autoscaling_min_write = optional(number, 5)
    autoscaling_max_write = optional(number, 100)
    target_utilization    = optional(number, 70)
    enable_pitr        = optional(bool, true)
    gsi = optional(list(object({
      name               = string
      hash_key           = string
      hash_key_type      = optional(string, "S")
      range_key          = optional(string, "")
      range_key_type     = optional(string, "S")
      projection_type    = optional(string, "ALL")
      non_key_attributes = optional(list(string), [])
      read_capacity      = optional(number, 5)
      write_capacity     = optional(number, 5)
    })), [])
    ttl_attribute = optional(string, "")
    stream_enabled   = optional(bool, false)
    stream_view_type = optional(string, "NEW_AND_OLD_IMAGES")
  })

  validation {
    condition     = contains(["S", "N", "B"], var.dynamodb_config.hash_key_type)
    error_message = "dynamodb_config.hash_key_type must be one of: S (String), N (Number), B (Binary)."
  }

  validation {
    condition     = contains(["PAY_PER_REQUEST", "PROVISIONED"], var.dynamodb_config.billing_mode)
    error_message = "dynamodb_config.billing_mode must be either PAY_PER_REQUEST or PROVISIONED."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled              = optional(bool, true)
    enable_encryption    = optional(bool, true)
    enable_deletion_protection = optional(bool, true)
  })
  default = {}
}
