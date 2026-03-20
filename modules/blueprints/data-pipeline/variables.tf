# =============================================================================
# TerraForge Blueprint: data-pipeline
# Blueprint-Level Input Variables
# =============================================================================
# This blueprint composes VPC, S3 Data Lake, Glue (ETL), and Athena (query)
# into a serverless data processing pipeline with raw/processed/curated layers.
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
  description = "Blueprint-level configuration for the data pipeline"
  type = object({
    # Data sources - where data comes from
    data_sources = optional(object({
      # S3 source buckets to grant read access
      s3_source_arns = optional(list(string), [])

      # Kinesis streams as data sources
      kinesis_streams = optional(map(object({
        shard_count      = optional(number, null) # null = use size profile
        retention_period = optional(number, 24)
      })), {})

      # JDBC connections (e.g., RDS, Redshift)
      jdbc_connections = optional(map(object({
        jdbc_url           = string
        secret_arn         = string  # Secrets Manager ARN for credentials
        availability_zone  = optional(string, "")
        security_group_ids = optional(list(string), [])
      })), {})
    }), {})

    # Processing configuration - Glue ETL jobs
    processing_config = optional(object({
      glue_version   = optional(string, "4.0")
      python_version = optional(string, "3")

      # ETL job definitions
      jobs = optional(map(object({
        description       = optional(string, "")
        script_location   = string                    # S3 path to Glue script
        worker_type       = optional(string, null)    # null = use size profile
        number_of_workers = optional(number, null)    # null = use size profile
        timeout           = optional(number, 2880)    # 48 hours default
        max_retries       = optional(number, 1)
        schedule          = optional(string, "")      # Cron expression (empty = manual)
        arguments         = optional(map(string), {})
        connections        = optional(list(string), [])
        bookmark_enabled  = optional(bool, true)
      })), {})

      # Glue crawlers for schema discovery
      crawlers = optional(map(object({
        description   = optional(string, "")
        s3_targets    = optional(list(string), [])
        jdbc_targets  = optional(list(string), [])
        schedule      = optional(string, "")
        classifiers   = optional(list(string), [])
      })), {})
    }), {})

    # Output configuration - Athena query engine
    output_config = optional(object({
      athena_workgroup_name       = optional(string, "primary")
      athena_output_location      = optional(string, "") # Empty = auto-create
      bytes_scanned_cutoff        = optional(number, null)
      enforce_workgroup_config    = optional(bool, true)
      publish_cloudwatch_metrics  = optional(bool, true)

      # Catalog databases
      databases = optional(map(object({
        description = optional(string, "")
      })), {})
    }), {})

    # Networking - VPC for Glue connections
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
    glue_version   = optional(string, "4.0")
    python_version = optional(string, "3")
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
    glue = optional(object({
      worker_type       = optional(string, "G.1X")
      number_of_workers = optional(number, 2)
    }), {})
    kinesis = optional(object({
      shard_count = optional(number, 1)
    }), {})
    s3 = optional(object({
      lifecycle_glacier_days     = optional(number, 90)
      lifecycle_expiration_days  = optional(number, 365)
      intelligent_tiering        = optional(bool, false)
    }), {})
    athena = optional(object({
      bytes_scanned_cutoff = optional(number, null)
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
    enable_data_quality_checks = optional(bool, false)
    enable_job_bookmarks       = optional(bool, true)
    enable_cloudwatch_metrics  = optional(bool, true)
    enable_lakeformation       = optional(bool, false)
    enable_cross_account_access = optional(bool, false)
  })
  default = {}
}
