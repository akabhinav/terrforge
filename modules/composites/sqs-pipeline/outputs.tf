# =============================================================================
# TerraForge Composite Module: sqs-pipeline
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    queue_id             = aws_sqs_queue.this[0].id
    dlq_id               = aws_sqs_queue.dlq[0].id
    consumer_function_id = aws_lambda_function.consumer[0].id
    event_source_mapping = aws_lambda_event_source_mapping.this[0].uuid
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    queue_arn             = aws_sqs_queue.this[0].arn
    dlq_arn               = aws_sqs_queue.dlq[0].arn
    consumer_function_arn = aws_lambda_function.consumer[0].arn
    consumer_role_arn     = aws_iam_role.consumer[0].arn
    kms_key_arn           = var.feature_flags.enable_encryption ? aws_kms_key.sqs[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    queue_url = aws_sqs_queue.this[0].url
    dlq_url   = aws_sqs_queue.dlq[0].url
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module     = "terrforge/composites/sqs-pipeline"
    version    = "1.0.0"
    enabled    = var.feature_flags.enabled
    fifo_queue = var.feature_flags.enabled ? var.feature_flags.fifo_queue : false
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "queue_url" {
  description = "The URL of the SQS queue."
  value       = var.feature_flags.enabled ? aws_sqs_queue.this[0].url : null
}

output "queue_arn" {
  description = "The ARN of the SQS queue."
  value       = var.feature_flags.enabled ? aws_sqs_queue.this[0].arn : null
}

output "dlq_url" {
  description = "The URL of the dead letter queue."
  value       = var.feature_flags.enabled ? aws_sqs_queue.dlq[0].url : null
}

output "dlq_arn" {
  description = "The ARN of the dead letter queue."
  value       = var.feature_flags.enabled ? aws_sqs_queue.dlq[0].arn : null
}

output "consumer_function_arn" {
  description = "The ARN of the Lambda consumer function."
  value       = var.feature_flags.enabled ? aws_lambda_function.consumer[0].arn : null
}
