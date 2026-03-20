# =============================================================================
# TerraForge Blueprint: data-pipeline
# Addon Integration - Conditionally Enabled Feature Modules
# =============================================================================

# -----------------------------------------------------------------------------
# Addon: Monitoring
# CloudWatch dashboards for Glue job runs, S3 metrics, Kinesis throughput,
# and Athena query performance.
# -----------------------------------------------------------------------------
module "addon_monitoring" {
  source = "../../composites/addon-monitoring"
  count  = lookup(var.enabled_addons, "monitoring", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    glue_job_names         = { for k, v in aws_glue_job.jobs : k => v.name }
    s3_bucket_name         = module.data_lake.bucket_name
    kinesis_stream_names   = { for k, v in aws_kinesis_stream.streams : k => v.name }
    athena_workgroup_name  = aws_athena_workgroup.this.name
  }

  config = try(var.enabled_addons["monitoring"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Alerting
# SNS alerts for Glue job failures, Kinesis iterator age, and S3 errors.
# -----------------------------------------------------------------------------
module "addon_alerting" {
  source = "../../composites/addon-alerting"
  count  = lookup(var.enabled_addons, "alerting", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    glue_job_names       = { for k, v in aws_glue_job.jobs : k => v.name }
    kinesis_stream_names = { for k, v in aws_kinesis_stream.streams : k => v.name }
    s3_bucket_name       = module.data_lake.bucket_name
  }

  config = try(var.enabled_addons["alerting"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Backup
# AWS Backup for S3 data lake buckets.
# Protects against accidental deletion of critical data.
# -----------------------------------------------------------------------------
module "addon_backup" {
  source = "../../composites/addon-backup"
  count  = lookup(var.enabled_addons, "backup", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    s3_bucket_arns = [
      module.data_lake.bucket_arn,
      aws_s3_bucket.athena_results.arn
    ]
  }

  config = merge(
    {
      backup_schedule     = local.is_production ? "cron(0 2 * * ? *)" : "cron(0 2 ? * SUN *)"
      retention_days      = local.is_production ? 90 : 30
      enable_cross_region = local.is_production
    },
    try(var.enabled_addons["backup"].config, {})
  )
}
