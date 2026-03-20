# =============================================================================
# TerraForge Blueprint: event-driven
# Aggregated Outputs from All Composites
# =============================================================================

# -----------------------------------------------------------------------------
# VPC Outputs (when deployed in VPC)
# -----------------------------------------------------------------------------
output "vpc_id" {
  description = "The VPC ID (null if not deployed in VPC)"
  value       = local.deploy_in_vpc ? module.vpc[0].vpc_id : null
}

output "private_subnet_ids" {
  description = "Private subnet IDs (empty if not deployed in VPC)"
  value       = local.deploy_in_vpc ? module.vpc[0].private_subnet_ids : []
}

# -----------------------------------------------------------------------------
# SQS Queue Outputs
# -----------------------------------------------------------------------------
output "queue_urls" {
  description = "Map of queue name to SQS queue URL"
  value       = { for k, v in module.queues : k => v.queue_url }
}

output "queue_arns" {
  description = "Map of queue name to SQS queue ARN"
  value       = { for k, v in module.queues : k => v.queue_arn }
}

output "dlq_urls" {
  description = "Map of queue name to dead-letter queue URL"
  value       = { for k, v in module.queues : k => v.dlq_url }
}

output "dlq_arns" {
  description = "Map of queue name to dead-letter queue ARN"
  value       = { for k, v in module.queues : k => v.dlq_arn }
}

# -----------------------------------------------------------------------------
# Lambda Consumer Outputs
# -----------------------------------------------------------------------------
output "consumer_function_names" {
  description = "Map of queue name to consumer Lambda function name"
  value       = { for k, v in module.queue_consumers : k => v.function_name }
}

output "consumer_function_arns" {
  description = "Map of queue name to consumer Lambda function ARN"
  value       = { for k, v in module.queue_consumers : k => v.function_arn }
}

# -----------------------------------------------------------------------------
# API Gateway Outputs
# -----------------------------------------------------------------------------
output "api_endpoint" {
  description = "The API Gateway HTTP endpoint URL"
  value       = length(aws_apigatewayv2_api.this) > 0 ? "${aws_apigatewayv2_api.this[0].api_endpoint}/${local.api_stage_name}" : null
}

output "api_id" {
  description = "The API Gateway ID"
  value       = length(aws_apigatewayv2_api.this) > 0 ? aws_apigatewayv2_api.this[0].id : null
}

output "api_handler_function_names" {
  description = "Map of route to API handler Lambda function name"
  value       = { for k, v in module.api_handlers : k => v.function_name }
}

output "api_handler_function_arns" {
  description = "Map of route to API handler Lambda function ARN"
  value       = { for k, v in module.api_handlers : k => v.function_arn }
}

# -----------------------------------------------------------------------------
# DynamoDB Outputs
# -----------------------------------------------------------------------------
output "table_names" {
  description = "Map of table key to DynamoDB table name"
  value       = { for k, v in module.tables : k => v.table_name }
}

output "table_arns" {
  description = "Map of table key to DynamoDB table ARN"
  value       = { for k, v in module.tables : k => v.table_arn }
}

output "table_stream_arns" {
  description = "Map of table key to DynamoDB stream ARN (for tables with streams enabled)"
  value       = { for k, v in module.tables : k => v.stream_arn if v.stream_arn != null }
}

# -----------------------------------------------------------------------------
# Addon Outputs
# -----------------------------------------------------------------------------
output "addon_outputs" {
  description = "Aggregated outputs from all enabled addons"
  value = {
    monitoring = try(module.addon_monitoring[0].outputs, null)
    alerting   = try(module.addon_alerting[0].outputs, null)
    secrets    = try(module.addon_secrets[0].outputs, null)
  }
}

# -----------------------------------------------------------------------------
# Blueprint Summary
# -----------------------------------------------------------------------------
output "blueprint_summary" {
  description = "Summary of the deployed blueprint configuration"
  value = {
    blueprint    = "event-driven"
    size_profile = var.resolved_sizes.profile
    queue_count  = length(var.blueprint_config.queues)
    table_count  = length(try(var.blueprint_config.database.tables, {}))
    api_enabled  = try(var.blueprint_config.api.enabled, true)
    vpc_deployed = local.deploy_in_vpc
    environment  = var.context.environment
    addons       = keys(var.enabled_addons)
  }
}
