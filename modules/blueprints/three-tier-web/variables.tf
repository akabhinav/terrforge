# =============================================================================
# TerraForge Blueprint: three-tier-web
# Blueprint-Level Input Variables
# =============================================================================
# This blueprint composes VPC, Compute (ECS Fargate or EKS), Database (Aurora),
# and CDN (CloudFront) composites into a full three-tier web application.
# =============================================================================

# -----------------------------------------------------------------------------
# Context - Standard TerraForge context object passed through all modules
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
# Blueprint Configuration - Defines the architecture choices
# -----------------------------------------------------------------------------
variable "blueprint_config" {
  description = "Blueprint-level configuration for the three-tier web application"
  type = object({
    # Compute layer configuration
    compute = object({
      type              = optional(string, "ecs-fargate") # ecs-fargate | eks
      container_image   = optional(string, "")
      container_port    = optional(number, 8080)
      desired_count     = optional(number, null) # null = use size profile
      cpu               = optional(number, null) # null = use size profile
      memory            = optional(number, null) # null = use size profile
      health_check_path = optional(string, "/health")
      min_capacity      = optional(number, null)
      max_capacity      = optional(number, null)
    })

    # Database layer configuration
    database = object({
      engine               = optional(string, "aurora-postgresql") # aurora-postgresql | aurora-mysql
      engine_version       = optional(string, null)                # null = use resolved_versions
      instance_count       = optional(number, null)                # null = use size profile
      instance_class       = optional(string, null)                # null = use size profile
      database_name        = optional(string, "app")
      deletion_protection  = optional(bool, null) # null = auto (true for prod)
      backup_retention_days = optional(number, null)
      skip_final_snapshot  = optional(bool, null)
    })

    # Networking configuration
    networking = object({
      vpc_cidr           = optional(string, null) # null = use size profile
      azs                = optional(list(string), [])
      single_nat_gateway = optional(bool, null) # null = auto (true for non-prod)
      enable_vpc_flow_logs = optional(bool, false)
    })

    # CDN configuration
    cdn = optional(object({
      enabled             = optional(bool, true)
      domain_name         = optional(string, "")
      certificate_arn     = optional(string, "")
      price_class         = optional(string, null) # null = use size profile
      custom_error_responses = optional(list(object({
        error_code         = number
        response_code      = number
        response_page_path = string
      })), [])
    }), { enabled = true })
  })

  validation {
    condition     = contains(["ecs-fargate", "eks"], var.blueprint_config.compute.type)
    error_message = "Compute type must be either 'ecs-fargate' or 'eks'."
  }

  validation {
    condition     = contains(["aurora-postgresql", "aurora-mysql"], var.blueprint_config.database.engine)
    error_message = "Database engine must be either 'aurora-postgresql' or 'aurora-mysql'."
  }
}

# -----------------------------------------------------------------------------
# Resolved Versions - From channel resolver (pinned dependency versions)
# -----------------------------------------------------------------------------
variable "resolved_versions" {
  description = "Resolved dependency versions from the TerraForge channel resolver"
  type = object({
    aurora_postgresql = optional(string, "15.4")
    aurora_mysql      = optional(string, "3.04.0")
    ecs_platform      = optional(string, "1.4.0")
    eks_version       = optional(string, "1.29")
  })
  default = {}
}

# -----------------------------------------------------------------------------
# Resolved Sizes - From size resolver (resource sizing values)
# -----------------------------------------------------------------------------
variable "resolved_sizes" {
  description = "Resolved size profile values from the TerraForge size resolver"
  type = object({
    profile = optional(string, "small")
    compute = optional(object({
      cpu           = optional(number, 256)
      memory        = optional(number, 512)
      desired_count = optional(number, 1)
      min_capacity  = optional(number, 1)
      max_capacity  = optional(number, 4)
    }), {})
    database = optional(object({
      instance_class        = optional(string, "db.t4g.medium")
      instance_count        = optional(number, 1)
      backup_retention_days = optional(number, 7)
    }), {})
    networking = optional(object({
      vpc_cidr           = optional(string, "10.0.0.0/16")
      single_nat_gateway = optional(bool, true)
    }), {})
    cdn = optional(object({
      price_class = optional(string, "PriceClass_100")
    }), {})
  })
  default = {}
}

# -----------------------------------------------------------------------------
# Addons - Feature modules that can be enabled/disabled
# -----------------------------------------------------------------------------
variable "enabled_addons" {
  description = "Map of addon names to their configuration. Supported: monitoring, alerting, secrets, backup"
  type = map(object({
    enabled = optional(bool, true)
    config  = optional(map(string), {})
  }))
  default = {}
}

# -----------------------------------------------------------------------------
# Feature Flags - Toggle optional blueprint behaviors
# -----------------------------------------------------------------------------
variable "feature_flags" {
  description = "Feature flags to toggle optional blueprint behaviors"
  type = object({
    enable_waf               = optional(bool, false)
    enable_service_mesh      = optional(bool, false)
    enable_container_insights = optional(bool, true)
    enable_performance_insights = optional(bool, true)
    enable_execute_command   = optional(bool, false) # ECS Exec for debugging
    create_dns_records       = optional(bool, false)
  })
  default = {}
}
