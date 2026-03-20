# =============================================================================
# TerraForge Composite Module: s3-data-lake
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    bucket_id      = aws_s3_bucket.this[0].id
    logging_bucket = var.feature_flags.enable_logging ? aws_s3_bucket.logging[0].id : null
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    bucket_arn         = aws_s3_bucket.this[0].arn
    kms_key_arn        = var.datalake_config.encryption_type == "aws:kms" ? aws_kms_key.this[0].arn : null
    replication_role   = var.datalake_config.enable_replication ? aws_iam_role.replication[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    bucket_domain_name          = aws_s3_bucket.this[0].bucket_domain_name
    bucket_regional_domain_name = aws_s3_bucket.this[0].bucket_regional_domain_name
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module          = "terrforge/composites/s3-data-lake"
    version         = "1.0.0"
    enabled         = var.feature_flags.enabled
    encryption_type = var.feature_flags.enabled ? var.datalake_config.encryption_type : null
    versioning      = var.feature_flags.enabled ? var.datalake_config.enable_versioning : false
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "bucket_id" {
  description = "The ID of the S3 bucket."
  value       = var.feature_flags.enabled ? aws_s3_bucket.this[0].id : null
}

output "bucket_arn" {
  description = "The ARN of the S3 bucket."
  value       = var.feature_flags.enabled ? aws_s3_bucket.this[0].arn : null
}

output "bucket_domain_name" {
  description = "The bucket domain name."
  value       = var.feature_flags.enabled ? aws_s3_bucket.this[0].bucket_domain_name : null
}
