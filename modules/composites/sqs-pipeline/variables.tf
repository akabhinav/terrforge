# =============================================================================
# TerraForge Composite Module: sqs-pipeline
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
# SQS Pipeline Configuration
# -----------------------------------------------------------------------------
variable "sqs_config" {
  description = "Configuration for the SQS queue, DLQ, and Lambda consumer."
  type = object({
    queue_name            = optional(string, "")
    visibility_timeout    = optional(number, 30)
    message_retention     = optional(number, 345600)
    max_receive_count     = optional(number, 3)
    dlq_message_retention = optional(number, 1209600)
    lambda_runtime        = optional(string, "python3.12")
    lambda_handler        = optional(string, "index.handler")
    lambda_memory         = optional(number, 256)
    lambda_timeout        = optional(number, 30)
    batch_size            = optional(number, 10)
    source_path           = optional(string, "")
    s3_bucket             = optional(string, "")
    s3_key                = optional(string, "")
  })

  validation {
    condition     = var.sqs_config.visibility_timeout >= 0 && var.sqs_config.visibility_timeout <= 43200
    error_message = "sqs_config.visibility_timeout must be between 0 and 43200 seconds."
  }

  validation {
    condition     = var.sqs_config.message_retention >= 60 && var.sqs_config.message_retention <= 1209600
    error_message = "sqs_config.message_retention must be between 60 and 1209600 seconds."
  }

  validation {
    condition     = var.sqs_config.max_receive_count >= 1
    error_message = "sqs_config.max_receive_count must be at least 1."
  }

  validation {
    condition     = var.sqs_config.batch_size >= 1 && var.sqs_config.batch_size <= 10000
    error_message = "sqs_config.batch_size must be between 1 and 10000."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                  = optional(bool, true)
    enable_encryption        = optional(bool, true)
    enable_content_dedup     = optional(bool, false)
    fifo_queue               = optional(bool, false)
    max_batching_window      = optional(number, 0)
    log_retention_days       = optional(number, 30)
    enable_xray_tracing      = optional(bool, false)
  })
  default = {}
}
