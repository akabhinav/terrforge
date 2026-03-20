# =============================================================================
# TerraForge Composite Module: dynamodb-table
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/dynamodb-table"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  table_name = coalesce(var.dynamodb_config.table_name, "${local.name_prefix}-table")

  # Build GSI map for for_each
  gsi_map = { for gsi in var.dynamodb_config.gsi : gsi.name => gsi }

  # Determine if autoscaling should be enabled
  autoscaling_enabled = var.dynamodb_config.enable_autoscaling && var.dynamodb_config.billing_mode == "PROVISIONED"
}
