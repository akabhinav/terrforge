# =============================================================================
# TerraForge Blueprint: three-tier-web
# Addon Integration - Conditionally Enabled Feature Modules
# =============================================================================
# Addons are optional feature modules that can be toggled via enabled_addons.
# Each addon receives context and relevant outputs from the core composites.
# =============================================================================

# -----------------------------------------------------------------------------
# Addon: Monitoring
# Deploys CloudWatch dashboards, metrics, and alarms for all layers.
# Receives ARNs/IDs from compute, database, and CDN for metric configuration.
# -----------------------------------------------------------------------------
module "addon_monitoring" {
  source = "../../composites/addon-monitoring"
  count  = lookup(var.enabled_addons, "monitoring", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    # Wire compute metrics
    ecs_cluster_name = local.use_ecs ? module.ecs[0].cluster_name : null
    ecs_service_name = local.use_ecs ? module.ecs[0].service_name : null
    eks_cluster_name = local.use_eks ? module.eks[0].cluster_name : null

    # Wire database metrics
    rds_cluster_id = module.database.cluster_id

    # Wire CDN metrics
    cloudfront_distribution_id = var.blueprint_config.cdn.enabled ? module.cdn[0].distribution_id : null
  }

  config = try(var.enabled_addons["monitoring"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Alerting
# Deploys SNS topics and CloudWatch alarm actions for critical thresholds.
# Depends on monitoring addon outputs for alarm source metrics.
# -----------------------------------------------------------------------------
module "addon_alerting" {
  source = "../../composites/addon-alerting"
  count  = lookup(var.enabled_addons, "alerting", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    ecs_cluster_name           = local.use_ecs ? module.ecs[0].cluster_name : null
    ecs_service_name           = local.use_ecs ? module.ecs[0].service_name : null
    rds_cluster_id             = module.database.cluster_id
    cloudfront_distribution_id = var.blueprint_config.cdn.enabled ? module.cdn[0].distribution_id : null
  }

  config = try(var.enabled_addons["alerting"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Secrets Management
# Deploys Secrets Manager secrets and IAM policies for secure credential access.
# Wires database credentials to compute layer via IAM task role policies.
# -----------------------------------------------------------------------------
module "addon_secrets" {
  source = "../../composites/addon-secrets"
  count  = lookup(var.enabled_addons, "secrets", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    # Wire database secret ARN for rotation configuration
    database_secret_arn = module.database.master_secret_arn

    # Wire compute task role for secret access policy
    task_role_arn = local.use_ecs ? module.ecs[0].task_role_arn : module.eks[0].pod_role_arn
  }

  config = try(var.enabled_addons["secrets"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Backup
# Deploys AWS Backup vault and plans for database and EFS volumes.
# Configures backup schedules and retention based on environment.
# -----------------------------------------------------------------------------
module "addon_backup" {
  source = "../../composites/addon-backup"
  count  = lookup(var.enabled_addons, "backup", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    # Wire RDS cluster ARN for backup selection
    rds_cluster_arn = module.database.cluster_arn
  }

  # Production environments get more frequent backups and longer retention
  config = merge(
    {
      backup_schedule     = local.is_production ? "cron(0 2 * * ? *)" : "cron(0 2 ? * SUN *)"
      retention_days      = local.is_production ? 35 : 7
      enable_cross_region = local.is_production
    },
    try(var.enabled_addons["backup"].config, {})
  )
}
