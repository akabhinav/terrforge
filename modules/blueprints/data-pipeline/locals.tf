# =============================================================================
# TerraForge Blueprint: data-pipeline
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
      "terraform:module"      = "terrforge/blueprints/data-pipeline"
      "terraform:managed"     = "true"
      "terrforge:namespace"   = var.context.namespace
      "terrforge:env"         = var.context.environment
      "terrforge:name"        = var.context.name
      "terrforge:blueprint"   = "data-pipeline"
      "terrforge:size-profile" = var.resolved_sizes.profile
    }
  )

  # ---------------------------------------------------------------------------
  # Size profile resolution
  # ---------------------------------------------------------------------------
  glue_worker_type       = var.resolved_sizes.glue.worker_type
  glue_number_of_workers = var.resolved_sizes.glue.number_of_workers
  kinesis_shard_count    = var.resolved_sizes.kinesis.shard_count

  s3_lifecycle_glacier_days    = var.resolved_sizes.s3.lifecycle_glacier_days
  s3_lifecycle_expiration_days = var.resolved_sizes.s3.lifecycle_expiration_days
  s3_intelligent_tiering       = var.resolved_sizes.s3.intelligent_tiering

  athena_bytes_scanned_cutoff = var.resolved_sizes.athena.bytes_scanned_cutoff

  # ---------------------------------------------------------------------------
  # Environment-aware defaults
  # ---------------------------------------------------------------------------
  is_production = var.context.environment == "prod"
  deploy_in_vpc = var.blueprint_config.networking.deploy_in_vpc

  azs = length(var.blueprint_config.networking.azs) > 0 ? var.blueprint_config.networking.azs : [
    "${var.context.region}a",
    "${var.context.region}b",
    "${var.context.region}c",
  ]

  vpc_cidr = coalesce(var.blueprint_config.networking.vpc_cidr, "10.0.0.0/16")

  # ---------------------------------------------------------------------------
  # Data lake layer paths (convention: raw → processed → curated)
  # ---------------------------------------------------------------------------
  data_lake_layers = ["raw", "processed", "curated"]
}
