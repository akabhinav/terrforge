# =============================================================================
# TerraForge Composite Module: ecs-fargate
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
# ECS Fargate Configuration
# -----------------------------------------------------------------------------
variable "ecs_config" {
  description = "Configuration for the ECS Fargate service and task."
  type = object({
    service_name = optional(string, "")
    containers = list(object({
      name              = string
      image             = string
      port              = optional(number, null)
      cpu               = optional(number, 256)
      memory            = optional(number, 512)
      health_check_path = optional(string, null)
    }))
    desired_count          = optional(number, 2)
    enable_execute_command = optional(bool, false)
    deployment_config = optional(object({
      maximum_percent         = optional(number, 200)
      minimum_healthy_percent = optional(number, 100)
    }), {})
  })

  validation {
    condition     = length(var.ecs_config.containers) > 0
    error_message = "At least one container must be defined."
  }

  validation {
    condition     = var.ecs_config.desired_count >= 0
    error_message = "ecs_config.desired_count must be >= 0."
  }
}

# -----------------------------------------------------------------------------
# VPC References
# -----------------------------------------------------------------------------
variable "vpc_id" {
  description = "The ID of the VPC where ECS resources will be deployed."
  type        = string
}

variable "subnet_ids" {
  description = "List of subnet IDs for the ECS tasks and ALB."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "At least 2 subnet IDs are required for high availability."
  }
}

variable "public_subnet_ids" {
  description = "List of public subnet IDs for the ALB. Defaults to subnet_ids if not specified."
  type        = list(string)
  default     = []
}

# -----------------------------------------------------------------------------
# Standard Module Contract: feature_flags
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to enable/disable optional module functionality."
  type = object({
    enabled                = optional(bool, true)
    enable_alb             = optional(bool, true)
    enable_service_connect = optional(bool, false)
    assign_public_ip       = optional(bool, false)
    enable_autoscaling     = optional(bool, false)
    min_capacity           = optional(number, 1)
    max_capacity           = optional(number, 10)
    target_cpu_utilization = optional(number, 70)
  })
  default = {}
}
