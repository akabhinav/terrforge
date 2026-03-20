# =============================================================================
# TerraForge Blueprint: ml-training
# Blueprint-Level Input Variables
# =============================================================================
# This blueprint composes VPC, S3 Data Lake, SageMaker resources (notebook,
# training jobs, model, endpoint), and EFS for an ML training platform.
# =============================================================================

# -----------------------------------------------------------------------------
# Context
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
  description = "Blueprint-level configuration for the ML training platform"
  type = object({
    # SageMaker notebook instance configuration
    notebook_config = optional(object({
      instance_type         = optional(string, null)   # null = use size profile
      volume_size           = optional(number, null)   # GB, null = use size profile
      direct_internet_access = optional(string, "Enabled")
      root_access           = optional(string, "Enabled")
      platform_identifier   = optional(string, "notebook-al2-v2")
      lifecycle_config_name = optional(string, "")
      additional_code_repos = optional(list(string), [])
    }), {})

    # ML framework and training configuration
    framework = optional(object({
      name    = optional(string, "pytorch")  # pytorch | tensorflow | sklearn | xgboost
      version = optional(string, "")         # Empty = latest
    }), {})

    # Training job defaults
    training = optional(object({
      instance_type   = optional(string, null)  # null = use size profile
      instance_count  = optional(number, 1)
      volume_size     = optional(number, null)  # GB, null = use size profile
      max_runtime     = optional(number, 86400) # seconds (24 hours)
      spot_enabled    = optional(bool, false)
      spot_max_wait   = optional(number, 172800) # seconds (48 hours)
    }), {})

    # Model endpoint configuration (optional - for serving)
    endpoint = optional(object({
      enabled          = optional(bool, false)
      instance_type    = optional(string, null)
      instance_count   = optional(number, 1)
      data_capture_pct = optional(number, 0)  # 0-100, percentage of requests to capture
    }), {})

    # EFS configuration for shared data
    efs = optional(object({
      enabled           = optional(bool, true)
      throughput_mode   = optional(string, null)  # null = use size profile
      provisioned_throughput = optional(number, null)
      performance_mode  = optional(string, "generalPurpose")
    }), {})

    # Networking
    networking = optional(object({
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
    pytorch_version    = optional(string, "2.1.0")
    tensorflow_version = optional(string, "2.14.0")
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
    notebook = optional(object({
      instance_type = optional(string, "ml.t3.medium")
      volume_size   = optional(number, 20)
    }), {})
    training = optional(object({
      instance_type = optional(string, "ml.m5.large")
      volume_size   = optional(number, 50)
    }), {})
    endpoint = optional(object({
      instance_type = optional(string, "ml.m5.large")
    }), {})
    efs = optional(object({
      throughput_mode        = optional(string, "bursting")
      provisioned_throughput = optional(number, null)
    }), {})
    networking = optional(object({
      vpc_cidr           = optional(string, "10.0.0.0/16")
      single_nat_gateway = optional(bool, true)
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
    enable_model_registry   = optional(bool, false)
    enable_experiment_tracking = optional(bool, true)
    enable_data_capture     = optional(bool, false)
    enable_network_isolation = optional(bool, false)
    enable_inter_container_encryption = optional(bool, true)
  })
  default = {}
}
