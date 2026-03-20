# =============================================================================
# TerraForge Composite Module: lambda-api
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/lambda-api"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  function_name     = coalesce(var.lambda_config.function_name, "${local.name_prefix}-fn")
  api_gateway_name  = coalesce(var.lambda_config.api_gateway_name, "${local.name_prefix}-api")
  stage_name        = coalesce(var.lambda_config.stage_name, var.context.environment)
}
