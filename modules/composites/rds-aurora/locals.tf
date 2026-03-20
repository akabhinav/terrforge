# =============================================================================
# TerraForge Composite Module: rds-aurora
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/rds-aurora"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  # Determine engine family for parameter groups
  engine_family = var.rds_config.engine == "aurora-postgresql" ? "aurora-postgresql${split(".", var.rds_config.engine_version)[0]}" : "aurora-mysql${split(".", var.rds_config.engine_version)[0]}"

  # Port based on engine type
  port = var.rds_config.engine == "aurora-postgresql" ? 5432 : 3306
}
