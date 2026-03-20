# =============================================================================
# TerraForge Composite Module: rds-aurora
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    cluster_id        = aws_rds_cluster.this[0].id
    instance_ids      = aws_rds_cluster_instance.this[*].id
    security_group_id = aws_security_group.this[0].id
    subnet_group_name = aws_db_subnet_group.this[0].name
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    cluster_arn       = aws_rds_cluster.this[0].arn
    instance_arns     = aws_rds_cluster_instance.this[*].arn
    kms_key_arn       = var.rds_config.storage_encrypted ? aws_kms_key.this[0].arn : null
    secret_arn        = aws_secretsmanager_secret.master_password[0].arn
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    cluster_endpoint = aws_rds_cluster.this[0].endpoint
    reader_endpoint  = aws_rds_cluster.this[0].reader_endpoint
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module         = "terrforge/composites/rds-aurora"
    version        = "1.0.0"
    enabled        = var.feature_flags.enabled
    engine         = var.feature_flags.enabled ? var.rds_config.engine : null
    engine_version = var.feature_flags.enabled ? var.rds_config.engine_version : null
    instance_count = var.feature_flags.enabled ? var.rds_config.instance_count : 0
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "cluster_endpoint" {
  description = "The cluster writer endpoint."
  value       = var.feature_flags.enabled ? aws_rds_cluster.this[0].endpoint : null
}

output "reader_endpoint" {
  description = "The cluster reader endpoint."
  value       = var.feature_flags.enabled ? aws_rds_cluster.this[0].reader_endpoint : null
}

output "port" {
  description = "The port the cluster is listening on."
  value       = var.feature_flags.enabled ? local.port : null
}

output "database_name" {
  description = "The name of the default database."
  value       = var.feature_flags.enabled ? var.rds_config.database_name : null
}

output "master_username" {
  description = "The master username."
  value       = var.feature_flags.enabled ? var.rds_config.master_username : null
  sensitive   = true
}
