# =============================================================================
# TerraForge Composite Module: rds-aurora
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
# RDS Aurora Configuration
# -----------------------------------------------------------------------------
variable "rds_config" {
  description = "Configuration for the Aurora cluster and instances."
  type = object({
    engine                   = string
    engine_version           = string
    instance_class           = optional(string, "db.r6g.large")
    instance_count           = optional(number, 2)
    database_name            = string
    master_username          = optional(string, "admin")
    storage_encrypted        = optional(bool, true)
    backup_retention_period  = optional(number, 7)
    preferred_backup_window  = optional(string, "03:00-04:00")
    deletion_protection      = optional(bool, true)
    multi_az                 = optional(bool, true)
    skip_final_snapshot      = optional(bool, false)
  })

  validation {
    condition     = contains(["aurora-postgresql", "aurora-mysql"], var.rds_config.engine)
    error_message = "rds_config.engine must be either 'aurora-postgresql' or 'aurora-mysql'."
  }

  validation {
    condition     = var.rds_config.instance_count >= 1
    error_message = "rds_config.instance_count must be at least 1."
  }

  validation {
    condition     = var.rds_config.backup_retention_period >= 1 && var.rds_config.backup_retention_period <= 35
    error_message = "rds_config.backup_retention_period must be between 1 and 35."
  }

  validation {
    condition     = can(regex("^[a-z][a-z0-9_]*$", var.rds_config.database_name))
    error_message = "rds_config.database_name must start with a letter and contain only lowercase alphanumeric characters and underscores."
  }
}

# -----------------------------------------------------------------------------
# VPC References
# -----------------------------------------------------------------------------
variable "vpc_id" {
  description = "The ID of the VPC where Aurora will be deployed."
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs for the Aurora DB subnet group."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "At least 2 subnet IDs are required for Aurora (multi-AZ)."
  }
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                      = optional(bool, true)
    enable_performance_insights  = optional(bool, true)
    enable_enhanced_monitoring   = optional(bool, true)
    monitoring_interval          = optional(number, 60)
    enable_iam_authentication    = optional(bool, false)
    allowed_cidr_blocks          = optional(list(string), [])
    allowed_security_group_ids   = optional(list(string), [])
  })
  default = {}
}
