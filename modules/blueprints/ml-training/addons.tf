# =============================================================================
# TerraForge Blueprint: ml-training
# Addon Integration - Conditionally Enabled Feature Modules
# =============================================================================

# -----------------------------------------------------------------------------
# Addon: Monitoring
# CloudWatch dashboards for SageMaker notebook utilization, training job
# metrics, endpoint latency/throughput, and EFS performance.
# -----------------------------------------------------------------------------
module "addon_monitoring" {
  source = "../../composites/addon-monitoring"
  count  = lookup(var.enabled_addons, "monitoring", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    sagemaker_notebook_name = aws_sagemaker_notebook_instance.this.name
    sagemaker_endpoint_name = local.deploy_endpoint ? aws_sagemaker_endpoint.this[0].name : null
    s3_bucket_name          = module.data_lake.bucket_name
    efs_file_system_id      = local.deploy_efs ? aws_efs_file_system.this[0].id : null
  }

  config = try(var.enabled_addons["monitoring"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Alerting
# SNS alerts for training job failures, endpoint errors, EFS throughput
# limits, and S3 storage thresholds.
# -----------------------------------------------------------------------------
module "addon_alerting" {
  source = "../../composites/addon-alerting"
  count  = lookup(var.enabled_addons, "alerting", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    sagemaker_endpoint_name = local.deploy_endpoint ? aws_sagemaker_endpoint.this[0].name : null
    s3_bucket_name          = module.data_lake.bucket_name
    efs_file_system_id      = local.deploy_efs ? aws_efs_file_system.this[0].id : null
  }

  config = try(var.enabled_addons["alerting"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Backup
# AWS Backup for EFS file system and S3 data lake.
# Protects training data and model artifacts from accidental deletion.
# -----------------------------------------------------------------------------
module "addon_backup" {
  source = "../../composites/addon-backup"
  count  = lookup(var.enabled_addons, "backup", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    s3_bucket_arns     = [module.data_lake.bucket_arn]
    efs_file_system_id = local.deploy_efs ? aws_efs_file_system.this[0].id : null
  }

  config = merge(
    {
      backup_schedule     = local.is_production ? "cron(0 2 * * ? *)" : "cron(0 2 ? * SUN *)"
      retention_days      = local.is_production ? 90 : 14
      enable_cross_region = local.is_production
    },
    try(var.enabled_addons["backup"].config, {})
  )
}
