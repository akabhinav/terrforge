# =============================================================================
# TerraForge Composite Module: lambda-api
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
# Lambda API Configuration
# -----------------------------------------------------------------------------
variable "lambda_config" {
  description = "Configuration for the Lambda function and API Gateway."
  type = object({
    function_name         = optional(string, "")
    runtime               = optional(string, "python3.12")
    handler               = optional(string, "index.handler")
    memory_size           = optional(number, 256)
    timeout               = optional(number, 30)
    environment_variables = optional(map(string), {})
    api_gateway_name      = optional(string, "")
    stage_name            = optional(string, "")
    source_path           = optional(string, "")
    s3_bucket             = optional(string, "")
    s3_key                = optional(string, "")
  })

  validation {
    condition = contains([
      "python3.9", "python3.10", "python3.11", "python3.12",
      "nodejs18.x", "nodejs20.x",
      "java17", "java21",
      "dotnet6", "dotnet8",
      "ruby3.2", "ruby3.3",
      "provided.al2", "provided.al2023"
    ], var.lambda_config.runtime)
    error_message = "lambda_config.runtime must be a supported Lambda runtime."
  }

  validation {
    condition     = var.lambda_config.memory_size >= 128 && var.lambda_config.memory_size <= 10240
    error_message = "lambda_config.memory_size must be between 128 and 10240 MB."
  }

  validation {
    condition     = var.lambda_config.timeout >= 1 && var.lambda_config.timeout <= 900
    error_message = "lambda_config.timeout must be between 1 and 900 seconds."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                    = optional(bool, true)
    enable_xray_tracing        = optional(bool, true)
    enable_reserved_concurrency = optional(bool, false)
    reserved_concurrency       = optional(number, -1)
    log_retention_days         = optional(number, 30)
    enable_api_key             = optional(bool, false)
  })
  default = {}
}
