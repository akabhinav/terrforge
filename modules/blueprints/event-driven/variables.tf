# =============================================================================
# TerraForge Blueprint: event-driven
# Blueprint-Level Input Variables
# =============================================================================
# This blueprint composes VPC, SQS, Lambda, DynamoDB, and API Gateway into
# an event-driven serverless application with queue-based processing.
# =============================================================================

# -----------------------------------------------------------------------------
# Context - Standard TerraForge context object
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
  description = "Blueprint-level configuration for the event-driven application"
  type = object({
    # Queue configuration - supports multiple SQS queues with Lambda consumers
    queues = optional(map(object({
      delay_seconds              = optional(number, 0)
      max_message_size           = optional(number, 262144)
      message_retention_seconds  = optional(number, 345600)
      visibility_timeout_seconds = optional(number, 30)
      receive_wait_time_seconds  = optional(number, 20)    # Long polling
      max_receive_count          = optional(number, 3)      # Before DLQ
      enable_dlq                 = optional(bool, true)
      fifo                       = optional(bool, false)
      content_based_dedup        = optional(bool, false)

      # Lambda consumer for this queue
      consumer = optional(object({
        handler       = optional(string, "index.handler")
        runtime       = optional(string, "nodejs20.x")
        timeout       = optional(number, 30)
        memory_size   = optional(number, null) # null = use size profile
        source_path   = optional(string, "")
        environment   = optional(map(string), {})
        batch_size    = optional(number, 10)
        batch_window  = optional(number, 0)
        concurrency   = optional(number, null)
      }), {})
    })), {})

    # API Gateway configuration for HTTP-triggered Lambda functions
    api = optional(object({
      enabled     = optional(bool, true)
      name        = optional(string, "api")
      description = optional(string, "Event-driven API")
      stage_name  = optional(string, null) # null = use environment name

      # API routes with Lambda handlers
      routes = optional(map(object({
        method      = optional(string, "ANY")
        handler     = optional(string, "index.handler")
        runtime     = optional(string, "nodejs20.x")
        timeout     = optional(number, 29)
        memory_size = optional(number, null)
        source_path = optional(string, "")
        environment = optional(map(string), {})
      })), {})

      cors = optional(object({
        allow_origins = optional(list(string), ["*"])
        allow_methods = optional(list(string), ["GET", "POST", "PUT", "DELETE", "OPTIONS"])
        allow_headers = optional(list(string), ["Content-Type", "Authorization"])
        max_age       = optional(number, 3600)
      }), {})
    }), { enabled = true })

    # DynamoDB configuration
    database = optional(object({
      tables = optional(map(object({
        hash_key       = string
        range_key      = optional(string, null)
        billing_mode   = optional(string, null) # null = use size profile
        read_capacity  = optional(number, null)  # For PROVISIONED mode
        write_capacity = optional(number, null)  # For PROVISIONED mode
        attributes = list(object({
          name = string
          type = string # S, N, B
        }))
        global_secondary_indexes = optional(list(object({
          name            = string
          hash_key        = string
          range_key       = optional(string, null)
          projection_type = optional(string, "ALL")
        })), [])
        enable_ttl     = optional(bool, false)
        ttl_attribute  = optional(string, "ttl")
        stream_enabled = optional(bool, false)
        stream_view_type = optional(string, "NEW_AND_OLD_IMAGES")
      })), {})
    }), {})

    # Networking - optional VPC configuration for Lambda
    networking = optional(object({
      deploy_in_vpc      = optional(bool, false)
      vpc_cidr           = optional(string, null)
      azs                = optional(list(string), [])
      single_nat_gateway = optional(bool, true)
    }), {})
  })
}

# -----------------------------------------------------------------------------
# Resolved Versions
# -----------------------------------------------------------------------------
variable "resolved_versions" {
  description = "Resolved dependency versions from the TerraForge channel resolver"
  type = object({
    lambda_runtime_nodejs = optional(string, "nodejs20.x")
    lambda_runtime_python = optional(string, "python3.12")
  })
  default = {}
}

# -----------------------------------------------------------------------------
# Resolved Sizes
# -----------------------------------------------------------------------------
variable "resolved_sizes" {
  description = "Resolved size profile values from the TerraForge size resolver"
  type = object({
    profile = optional(string, "small")
    lambda = optional(object({
      default_memory_size     = optional(number, 128)
      default_timeout         = optional(number, 30)
      reserved_concurrency    = optional(number, null)
    }), {})
    sqs = optional(object({
      visibility_timeout_seconds = optional(number, 30)
      message_retention_seconds  = optional(number, 345600)
    }), {})
    dynamodb = optional(object({
      billing_mode   = optional(string, "PAY_PER_REQUEST")
      read_capacity  = optional(number, 5)
      write_capacity = optional(number, 5)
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
    enable_xray_tracing     = optional(bool, true)
    enable_dlq_alarms       = optional(bool, true)
    enable_api_access_logs  = optional(bool, true)
    enable_lambda_insights  = optional(bool, false)
    create_dns_records      = optional(bool, false)
  })
  default = {}
}
