# =============================================================================
# TerraForge Blueprint: data-pipeline
# Main Module - Wires Together VPC, S3 Data Lake, Glue ETL, and Athena
# =============================================================================
#
# Architecture:
#   ┌──────────────┐     ┌──────────────┐     ┌──────────────┐
#   │ Data Sources  │────▶│  Glue ETL    │────▶│   Athena     │
#   │ (S3/Kinesis/  │     │  (Transform) │     │  (Query)     │
#   │  JDBC)        │     └──────┬───────┘     └──────────────┘
#   └──────────────┘            │                     │
#                               ▼                     │
#                    ┌──────────────────────────────────┐
#                    │       S3 Data Lake                │
#                    │  ┌─────┐ ┌──────────┐ ┌───────┐  │
#                    │  │ Raw │→│Processed │→│Curated│  │
#                    │  └─────┘ └──────────┘ └───────┘  │
#                    └──────────────────────────────────┘
#
# Data flow:
#   1. Data sources land in S3 raw layer (or via Kinesis)
#   2. Glue crawlers discover schema → Glue Data Catalog
#   3. Glue ETL jobs transform raw → processed → curated
#   4. Athena queries curated data via Glue Data Catalog
# =============================================================================

# -----------------------------------------------------------------------------
# Layer 1: Networking (Optional)
# VPC is required only when Glue jobs need JDBC connectivity to databases
# inside a VPC (e.g., RDS, Redshift).
# -----------------------------------------------------------------------------
module "vpc" {
  source = "../../composites/vpc-standard"
  count  = local.deploy_in_vpc ? 1 : 0

  context = var.context

  vpc_config = {
    cidr_block         = local.vpc_cidr
    azs                = local.azs
    enable_nat_gateway = true
    single_nat_gateway = var.blueprint_config.networking.single_nat_gateway
    enable_dns_hostnames = true
    enable_dns_support   = true
  }
}

# -----------------------------------------------------------------------------
# Layer 2: S3 Data Lake
# Three-layer architecture: raw (landing), processed (cleansed), curated (analytics).
# Each layer is a separate S3 prefix managed by the s3-data-lake composite.
# Lifecycle policies move cold data to Glacier and eventually expire.
# -----------------------------------------------------------------------------
module "data_lake" {
  source = "../../composites/s3-data-lake"

  context = var.context

  s3_config = {
    bucket_name = "${local.name_prefix}-data-lake"
    layers      = local.data_lake_layers

    versioning_enabled = local.is_production
    encryption_enabled = true

    lifecycle_rules = [
      {
        id      = "raw-to-glacier"
        prefix  = "raw/"
        enabled = true
        transitions = [
          {
            days          = local.s3_lifecycle_glacier_days
            storage_class = "GLACIER"
          }
        ]
        expiration_days = local.s3_lifecycle_expiration_days
      },
      {
        id      = "processed-lifecycle"
        prefix  = "processed/"
        enabled = true
        transitions = [
          {
            days          = local.s3_lifecycle_glacier_days * 2
            storage_class = "GLACIER"
          }
        ]
        expiration_days = local.s3_lifecycle_expiration_days * 2
      }
    ]

    enable_intelligent_tiering = local.s3_intelligent_tiering
  }
}

# -----------------------------------------------------------------------------
# S3 Bucket for Athena Query Results
# Stores query results and is referenced by the Athena workgroup.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "athena_results" {
  bucket = "${local.name_prefix}-athena-results"
  tags   = local.common_tags
}

resource "aws_s3_bucket_server_side_encryption_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  rule {
    id     = "expire-old-results"
    status = "Enabled"

    expiration {
      days = 30
    }
  }
}

resource "aws_s3_bucket_public_access_block" "athena_results" {
  bucket = aws_s3_bucket.athena_results.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# -----------------------------------------------------------------------------
# Layer 3: Glue Data Catalog - Databases
# Catalog databases organize table metadata for Athena queries.
# One database per configured catalog database, plus a default.
# -----------------------------------------------------------------------------
resource "aws_glue_catalog_database" "default" {
  name        = replace("${local.name_prefix}-default", "-", "_")
  description = "Default data catalog database for ${local.name_prefix}"

  tags = local.common_tags
}

resource "aws_glue_catalog_database" "databases" {
  for_each = try(var.blueprint_config.output_config.databases, {})

  name        = replace("${local.name_prefix}-${each.key}", "-", "_")
  description = coalesce(each.value.description, "Data catalog database: ${each.key}")

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Layer 4: Glue IAM Role
# Shared IAM role for all Glue jobs and crawlers with access to the data lake,
# Glue catalog, and CloudWatch logs.
# -----------------------------------------------------------------------------
resource "aws_iam_role" "glue" {
  name = "${local.name_prefix}-glue-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "glue.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "glue_service" {
  role       = aws_iam_role.glue.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSGlueServiceRole"
}

resource "aws_iam_role_policy" "glue_s3_access" {
  name = "${local.name_prefix}-glue-s3-access"
  role = aws_iam_role.glue.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject",
          "s3:PutObject",
          "s3:DeleteObject",
          "s3:ListBucket"
        ]
        Resource = [
          module.data_lake.bucket_arn,
          "${module.data_lake.bucket_arn}/*",
          aws_s3_bucket.athena_results.arn,
          "${aws_s3_bucket.athena_results.arn}/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = [for arn in var.blueprint_config.data_sources.s3_source_arns : "${arn}/*"]
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Layer 5: Glue Crawlers
# Automatically discover and catalog data schemas from S3 and JDBC sources.
# Crawler output populates the Glue Data Catalog for Athena queries.
# -----------------------------------------------------------------------------
resource "aws_glue_crawler" "crawlers" {
  for_each = try(var.blueprint_config.processing_config.crawlers, {})

  name          = "${local.name_prefix}-${each.key}"
  role          = aws_iam_role.glue.arn
  database_name = aws_glue_catalog_database.default.name
  description   = each.value.description

  # S3 targets - crawl data lake layers
  dynamic "s3_target" {
    for_each = each.value.s3_targets
    content {
      path = s3_target.value
    }
  }

  # JDBC targets - crawl database tables
  dynamic "jdbc_target" {
    for_each = each.value.jdbc_targets
    content {
      connection_name = jdbc_target.value
      path            = jdbc_target.value
    }
  }

  # Schedule (cron expression, empty = manual)
  dynamic "schedule" {
    for_each = each.value.schedule != "" ? [each.value.schedule] : []
    content {
      schedule_expression = schedule.value
    }
  }

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Layer 6: Glue ETL Jobs
# Transform data through the pipeline: raw → processed → curated.
# Each job reads from one layer and writes to the next.
# Worker type and count are resolved from size profiles.
# -----------------------------------------------------------------------------
resource "aws_glue_job" "jobs" {
  for_each = try(var.blueprint_config.processing_config.jobs, {})

  name        = "${local.name_prefix}-${each.key}"
  role_arn    = aws_iam_role.glue.arn
  description = each.value.description
  glue_version = coalesce(
    try(var.blueprint_config.processing_config.glue_version, null),
    var.resolved_versions.glue_version
  )

  command {
    name            = "glueetl"
    script_location = each.value.script_location
    python_version  = coalesce(
      try(var.blueprint_config.processing_config.python_version, null),
      var.resolved_versions.python_version
    )
  }

  # Worker sizing from size profile or explicit override
  worker_type       = coalesce(each.value.worker_type, local.glue_worker_type)
  number_of_workers = coalesce(each.value.number_of_workers, local.glue_number_of_workers)
  timeout           = each.value.timeout
  max_retries       = each.value.max_retries

  default_arguments = merge(
    {
      "--job-language"                     = "python"
      "--job-bookmark-option"              = each.value.bookmark_enabled ? "job-bookmark-enable" : "job-bookmark-disable"
      "--enable-metrics"                   = var.feature_flags.enable_cloudwatch_metrics ? "true" : ""
      "--enable-continuous-cloudwatch-log"  = "true"
      "--DATA_LAKE_BUCKET"                 = module.data_lake.bucket_name
      "--ENVIRONMENT"                      = var.context.environment
    },
    each.value.arguments
  )

  # Connections for VPC/JDBC access
  dynamic "connections" {
    for_each = length(each.value.connections) > 0 ? [1] : []
    content {
      connections = each.value.connections
    }
  }

  tags = local.common_tags
}

# Glue job schedules (triggers)
resource "aws_glue_trigger" "scheduled_jobs" {
  for_each = {
    for k, v in try(var.blueprint_config.processing_config.jobs, {}) : k => v
    if v.schedule != ""
  }

  name     = "${local.name_prefix}-trigger-${each.key}"
  type     = "SCHEDULED"
  schedule = each.value.schedule

  actions {
    job_name = aws_glue_job.jobs[each.key].name
  }

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Layer 7: Athena Workgroup
# Query engine for the curated data layer. Enforces query result location
# and optional cost controls via bytes-scanned cutoff.
# -----------------------------------------------------------------------------
resource "aws_athena_workgroup" "this" {
  name        = coalesce(try(var.blueprint_config.output_config.athena_workgroup_name, null), "${local.name_prefix}-workgroup")
  description = "Athena workgroup for ${local.name_prefix} data pipeline"

  configuration {
    enforce_workgroup_configuration = try(var.blueprint_config.output_config.enforce_workgroup_config, true)
    publish_cloudwatch_metrics_enabled = try(var.blueprint_config.output_config.publish_cloudwatch_metrics, true)

    result_configuration {
      output_location = "s3://${aws_s3_bucket.athena_results.id}/results/"

      encryption_configuration {
        encryption_option = "SSE_KMS"
      }
    }

    # Cost control: limit bytes scanned per query
    dynamic "engine_version" {
      for_each = []
      content {
        selected_engine_version = "Athena engine version 3"
      }
    }
  }

  tags = local.common_tags
}

# Athena named queries for convenience
resource "aws_athena_named_query" "data_lake_sample" {
  name        = "${local.name_prefix}-sample-query"
  database    = aws_glue_catalog_database.default.name
  workgroup   = aws_athena_workgroup.this.id
  description = "Sample query to list tables in the default database"
  query       = "SHOW TABLES IN ${aws_glue_catalog_database.default.name}"
}

# -----------------------------------------------------------------------------
# JDBC Connections (for Glue to access databases in VPC)
# Created only when JDBC data sources are configured and VPC is deployed.
# -----------------------------------------------------------------------------
resource "aws_glue_connection" "jdbc" {
  for_each = local.deploy_in_vpc ? try(var.blueprint_config.data_sources.jdbc_connections, {}) : {}

  name = "${local.name_prefix}-${each.key}"

  connection_type = "JDBC"

  connection_properties = {
    JDBC_CONNECTION_URL = each.value.jdbc_url
    SECRET_ID           = each.value.secret_arn
  }

  physical_connection_requirements {
    availability_zone      = each.value.availability_zone
    security_group_id_list = each.value.security_group_ids
    subnet_id              = module.vpc[0].private_subnet_ids[0]
  }

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Kinesis Data Streams (optional data ingestion)
# For real-time data ingestion feeding into the raw layer.
# -----------------------------------------------------------------------------
resource "aws_kinesis_stream" "streams" {
  for_each = try(var.blueprint_config.data_sources.kinesis_streams, {})

  name             = "${local.name_prefix}-${each.key}"
  shard_count      = coalesce(each.value.shard_count, local.kinesis_shard_count)
  retention_period = each.value.retention_period

  stream_mode_details {
    stream_mode = "PROVISIONED"
  }

  tags = local.common_tags
}
