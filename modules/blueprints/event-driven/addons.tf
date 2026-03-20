# =============================================================================
# TerraForge Blueprint: event-driven
# Addon Integration - Conditionally Enabled Feature Modules
# =============================================================================

# -----------------------------------------------------------------------------
# Addon: Monitoring
# CloudWatch dashboards for Lambda invocations, SQS queue depths,
# DynamoDB consumed capacity, and API Gateway latency/errors.
# -----------------------------------------------------------------------------
module "addon_monitoring" {
  source = "../../composites/addon-monitoring"
  count  = lookup(var.enabled_addons, "monitoring", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    lambda_function_names = merge(
      { for k, v in module.queue_consumers : "consumer-${k}" => v.function_name },
      { for k, v in module.api_handlers : "api-${k}" => v.function_name }
    )
    sqs_queue_names      = { for k, v in module.queues : k => v.queue_name }
    dynamodb_table_names = { for k, v in module.tables : k => v.table_name }
    api_gateway_id       = length(aws_apigatewayv2_api.this) > 0 ? aws_apigatewayv2_api.this[0].id : null
  }

  config = try(var.enabled_addons["monitoring"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Alerting
# SNS alerts for DLQ message arrival, Lambda errors, high API latency,
# and DynamoDB throttling events.
# -----------------------------------------------------------------------------
module "addon_alerting" {
  source = "../../composites/addon-alerting"
  count  = lookup(var.enabled_addons, "alerting", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    lambda_function_names = merge(
      { for k, v in module.queue_consumers : "consumer-${k}" => v.function_name },
      { for k, v in module.api_handlers : "api-${k}" => v.function_name }
    )
    sqs_dlq_arns         = { for k, v in module.queues : k => v.dlq_arn }
    dynamodb_table_names = { for k, v in module.tables : k => v.table_name }
    api_gateway_id       = length(aws_apigatewayv2_api.this) > 0 ? aws_apigatewayv2_api.this[0].id : null
  }

  config = try(var.enabled_addons["alerting"].config, {})
}

# -----------------------------------------------------------------------------
# Addon: Secrets Management
# Manages application secrets in AWS Secrets Manager with IAM policies
# granting Lambda functions access to read secrets at runtime.
# -----------------------------------------------------------------------------
module "addon_secrets" {
  source = "../../composites/addon-secrets"
  count  = lookup(var.enabled_addons, "secrets", null) != null ? 1 : 0

  context     = var.context
  name_prefix = local.name_prefix
  tags        = local.common_tags

  targets = {
    lambda_role_arns = merge(
      { for k, v in module.queue_consumers : "consumer-${k}" => v.role_arn },
      { for k, v in module.api_handlers : "api-${k}" => v.role_arn }
    )
  }

  config = try(var.enabled_addons["secrets"].config, {})
}
