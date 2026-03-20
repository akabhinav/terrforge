# =============================================================================
# TerraForge Composite Module: dynamodb-table
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    table_id = aws_dynamodb_table.this[0].id
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    table_arn   = aws_dynamodb_table.this[0].arn
    kms_key_arn = var.feature_flags.enable_encryption ? aws_kms_key.this[0].arn : null
    stream_arn  = var.dynamodb_config.stream_enabled ? aws_dynamodb_table.this[0].stream_arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints (not applicable for DynamoDB table)."
  value       = {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module       = "terrforge/composites/dynamodb-table"
    version      = "1.0.0"
    enabled      = var.feature_flags.enabled
    billing_mode = var.feature_flags.enabled ? var.dynamodb_config.billing_mode : null
    gsi_count    = var.feature_flags.enabled ? length(var.dynamodb_config.gsi) : 0
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "table_id" {
  description = "The ID of the DynamoDB table."
  value       = var.feature_flags.enabled ? aws_dynamodb_table.this[0].id : null
}

output "table_arn" {
  description = "The ARN of the DynamoDB table."
  value       = var.feature_flags.enabled ? aws_dynamodb_table.this[0].arn : null
}

output "table_name" {
  description = "The name of the DynamoDB table."
  value       = var.feature_flags.enabled ? aws_dynamodb_table.this[0].name : null
}

output "stream_arn" {
  description = "The ARN of the DynamoDB stream (if enabled)."
  value       = var.feature_flags.enabled && var.dynamodb_config.stream_enabled ? aws_dynamodb_table.this[0].stream_arn : null
}
