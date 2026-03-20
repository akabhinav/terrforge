# =============================================================================
# TerraForge Composite Module: sqs-pipeline
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/sqs-pipeline"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  queue_name    = coalesce(var.sqs_config.queue_name, "${local.name_prefix}-queue")
  dlq_name      = "${local.queue_name}-dlq"
  function_name = "${local.name_prefix}-consumer"
}
