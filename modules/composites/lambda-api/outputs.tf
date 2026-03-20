# =============================================================================
# TerraForge Composite Module: lambda-api
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    function_name    = aws_lambda_function.this[0].function_name
    api_gateway_id   = aws_api_gateway_rest_api.this[0].id
    api_gateway_stage = aws_api_gateway_stage.this[0].stage_name
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    function_arn     = aws_lambda_function.this[0].arn
    api_gateway_arn  = aws_api_gateway_rest_api.this[0].arn
    execution_arn    = aws_api_gateway_rest_api.this[0].execution_arn
    lambda_role_arn  = aws_iam_role.lambda[0].arn
    log_group_arn    = aws_cloudwatch_log_group.lambda[0].arn
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    invoke_url = aws_api_gateway_stage.this[0].invoke_url
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module        = "terrforge/composites/lambda-api"
    version       = "1.0.0"
    enabled       = var.feature_flags.enabled
    function_name = var.feature_flags.enabled ? local.function_name : null
    runtime       = var.feature_flags.enabled ? var.lambda_config.runtime : null
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "function_arn" {
  description = "The ARN of the Lambda function."
  value       = var.feature_flags.enabled ? aws_lambda_function.this[0].arn : null
}

output "function_name" {
  description = "The name of the Lambda function."
  value       = var.feature_flags.enabled ? aws_lambda_function.this[0].function_name : null
}

output "invoke_url" {
  description = "The invoke URL of the API Gateway stage."
  value       = var.feature_flags.enabled ? aws_api_gateway_stage.this[0].invoke_url : null
}

output "api_gateway_id" {
  description = "The ID of the API Gateway REST API."
  value       = var.feature_flags.enabled ? aws_api_gateway_rest_api.this[0].id : null
}

output "log_group_name" {
  description = "The name of the CloudWatch log group."
  value       = var.feature_flags.enabled ? aws_cloudwatch_log_group.lambda[0].name : null
}
