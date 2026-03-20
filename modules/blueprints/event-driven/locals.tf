# =============================================================================
# TerraForge Blueprint: event-driven
# Local Values - Size Profile Resolution, Naming, Tag Aggregation
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Naming
  # ---------------------------------------------------------------------------
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  # ---------------------------------------------------------------------------
  # Tag aggregation
  # ---------------------------------------------------------------------------
  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"      = "terrforge/blueprints/event-driven"
      "terraform:managed"     = "true"
      "terrforge:namespace"   = var.context.namespace
      "terrforge:env"         = var.context.environment
      "terrforge:name"        = var.context.name
      "terrforge:blueprint"   = "event-driven"
      "terrforge:size-profile" = var.resolved_sizes.profile
    }
  )

  # ---------------------------------------------------------------------------
  # Size profile resolution
  # ---------------------------------------------------------------------------
  lambda_default_memory = var.resolved_sizes.lambda.default_memory_size
  lambda_default_timeout = var.resolved_sizes.lambda.default_timeout

  dynamodb_billing_mode  = var.resolved_sizes.dynamodb.billing_mode
  dynamodb_read_capacity  = var.resolved_sizes.dynamodb.read_capacity
  dynamodb_write_capacity = var.resolved_sizes.dynamodb.write_capacity

  # ---------------------------------------------------------------------------
  # Environment-aware defaults
  # ---------------------------------------------------------------------------
  is_production = var.context.environment == "prod"
  api_stage_name = coalesce(
    try(var.blueprint_config.api.stage_name, null),
    var.context.environment
  )

  # ---------------------------------------------------------------------------
  # VPC deployment flag
  # ---------------------------------------------------------------------------
  deploy_in_vpc = var.blueprint_config.networking.deploy_in_vpc

  # Availability zones
  azs = length(var.blueprint_config.networking.azs) > 0 ? var.blueprint_config.networking.azs : [
    "${var.context.region}a",
    "${var.context.region}b",
    "${var.context.region}c",
  ]

  # VPC CIDR
  vpc_cidr = coalesce(var.blueprint_config.networking.vpc_cidr, "10.0.0.0/16")
}
