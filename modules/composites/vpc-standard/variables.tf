# =============================================================================
# TerraForge Composite Module: vpc-standard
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

  validation {
    condition     = contains(["dev", "staging", "prod", "shared", "sandbox"], var.context.environment)
    error_message = "context.environment must be one of: dev, staging, prod, shared, sandbox."
  }
}

# -----------------------------------------------------------------------------
# VPC Configuration
# -----------------------------------------------------------------------------
variable "vpc_config" {
  description = "Configuration for the VPC and associated networking resources."
  type = object({
    cidr_block           = string
    azs                  = list(string)
    public_subnet_cidrs  = list(string)
    private_subnet_cidrs = list(string)
    enable_nat_gateway   = optional(bool, true)
    single_nat_gateway   = optional(bool, false)
    enable_flow_logs     = optional(bool, true)
    flow_log_retention   = optional(number, 30)
  })

  validation {
    condition     = can(cidrhost(var.vpc_config.cidr_block, 0))
    error_message = "vpc_config.cidr_block must be a valid CIDR block."
  }

  validation {
    condition     = length(var.vpc_config.azs) == length(var.vpc_config.public_subnet_cidrs)
    error_message = "The number of public_subnet_cidrs must match the number of azs."
  }

  validation {
    condition     = length(var.vpc_config.azs) == length(var.vpc_config.private_subnet_cidrs)
    error_message = "The number of private_subnet_cidrs must match the number of azs."
  }

  validation {
    condition     = var.vpc_config.flow_log_retention >= 1 && var.vpc_config.flow_log_retention <= 365
    error_message = "vpc_config.flow_log_retention must be between 1 and 365 days."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                 = optional(bool, true)
    enable_dns_support      = optional(bool, true)
    enable_dns_hostnames    = optional(bool, true)
    enable_s3_endpoint      = optional(bool, false)
    enable_dynamodb_endpoint = optional(bool, false)
  })
  default = {}
}
