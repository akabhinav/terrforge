# =============================================================================
# TerraForge Blueprint: ml-training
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
      "terraform:module"      = "terrforge/blueprints/ml-training"
      "terraform:managed"     = "true"
      "terrforge:namespace"   = var.context.namespace
      "terrforge:env"         = var.context.environment
      "terrforge:name"        = var.context.name
      "terrforge:blueprint"   = "ml-training"
      "terrforge:size-profile" = var.resolved_sizes.profile
    }
  )

  # ---------------------------------------------------------------------------
  # Size profile resolution
  # ---------------------------------------------------------------------------

  # Notebook sizing
  notebook_instance_type = coalesce(
    var.blueprint_config.notebook_config.instance_type,
    var.resolved_sizes.notebook.instance_type,
    "ml.t3.medium"
  )
  notebook_volume_size = coalesce(
    var.blueprint_config.notebook_config.volume_size,
    var.resolved_sizes.notebook.volume_size,
    20
  )

  # Training job sizing
  training_instance_type = coalesce(
    var.blueprint_config.training.instance_type,
    var.resolved_sizes.training.instance_type,
    "ml.m5.large"
  )
  training_volume_size = coalesce(
    var.blueprint_config.training.volume_size,
    var.resolved_sizes.training.volume_size,
    50
  )

  # Endpoint sizing
  endpoint_instance_type = coalesce(
    try(var.blueprint_config.endpoint.instance_type, null),
    var.resolved_sizes.endpoint.instance_type,
    "ml.m5.large"
  )

  # EFS sizing
  efs_throughput_mode = coalesce(
    try(var.blueprint_config.efs.throughput_mode, null),
    var.resolved_sizes.efs.throughput_mode,
    "bursting"
  )
  efs_provisioned_throughput = try(
    coalesce(var.blueprint_config.efs.provisioned_throughput, var.resolved_sizes.efs.provisioned_throughput),
    null
  )

  # Networking
  vpc_cidr = coalesce(
    var.blueprint_config.networking.vpc_cidr,
    var.resolved_sizes.networking.vpc_cidr,
    "10.0.0.0/16"
  )
  single_nat_gateway = coalesce(
    var.blueprint_config.networking.single_nat_gateway,
    var.resolved_sizes.networking.single_nat_gateway,
    true
  )

  azs = length(var.blueprint_config.networking.azs) > 0 ? var.blueprint_config.networking.azs : [
    "${var.context.region}a",
    "${var.context.region}b",
    "${var.context.region}c",
  ]

  # ---------------------------------------------------------------------------
  # Environment-aware defaults
  # ---------------------------------------------------------------------------
  is_production   = var.context.environment == "prod"
  deploy_endpoint = try(var.blueprint_config.endpoint.enabled, false)
  deploy_efs      = try(var.blueprint_config.efs.enabled, true)
}
