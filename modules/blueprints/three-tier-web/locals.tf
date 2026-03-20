# =============================================================================
# TerraForge Blueprint: three-tier-web
# Local Values - Size Profile Resolution, Naming, Tag Aggregation
# =============================================================================

locals {
  # ---------------------------------------------------------------------------
  # Naming convention: {namespace}-{environment}-{name}
  # ---------------------------------------------------------------------------
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  # ---------------------------------------------------------------------------
  # Tag aggregation - merge context tags with blueprint-level metadata
  # ---------------------------------------------------------------------------
  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"      = "terrforge/blueprints/three-tier-web"
      "terraform:managed"     = "true"
      "terrforge:namespace"   = var.context.namespace
      "terrforge:env"         = var.context.environment
      "terrforge:name"        = var.context.name
      "terrforge:blueprint"   = "three-tier-web"
      "terrforge:size-profile" = var.resolved_sizes.profile
    }
  )

  # ---------------------------------------------------------------------------
  # Size profile resolution
  # Blueprint config overrides take precedence over resolved_sizes (from profile)
  # Hierarchy: explicit blueprint_config > resolved_sizes > defaults
  # ---------------------------------------------------------------------------

  # Compute sizing
  compute_cpu           = coalesce(var.blueprint_config.compute.cpu, var.resolved_sizes.compute.cpu, 256)
  compute_memory        = coalesce(var.blueprint_config.compute.memory, var.resolved_sizes.compute.memory, 512)
  compute_desired_count = coalesce(var.blueprint_config.compute.desired_count, var.resolved_sizes.compute.desired_count, 1)
  compute_min_capacity  = coalesce(var.blueprint_config.compute.min_capacity, var.resolved_sizes.compute.min_capacity, 1)
  compute_max_capacity  = coalesce(var.blueprint_config.compute.max_capacity, var.resolved_sizes.compute.max_capacity, 4)

  # Database sizing
  db_instance_class        = coalesce(var.blueprint_config.database.instance_class, var.resolved_sizes.database.instance_class, "db.t4g.medium")
  db_instance_count        = coalesce(var.blueprint_config.database.instance_count, var.resolved_sizes.database.instance_count, 1)
  db_backup_retention_days = coalesce(var.blueprint_config.database.backup_retention_days, var.resolved_sizes.database.backup_retention_days, 7)

  # Networking sizing
  vpc_cidr           = coalesce(var.blueprint_config.networking.vpc_cidr, var.resolved_sizes.networking.vpc_cidr, "10.0.0.0/16")
  single_nat_gateway = coalesce(var.blueprint_config.networking.single_nat_gateway, var.resolved_sizes.networking.single_nat_gateway, var.context.environment != "prod")

  # CDN sizing
  cdn_price_class = try(coalesce(var.blueprint_config.cdn.price_class, var.resolved_sizes.cdn.price_class), "PriceClass_100")

  # ---------------------------------------------------------------------------
  # Environment-aware defaults
  # ---------------------------------------------------------------------------
  is_production       = var.context.environment == "prod"
  deletion_protection = coalesce(var.blueprint_config.database.deletion_protection, local.is_production)
  skip_final_snapshot = coalesce(var.blueprint_config.database.skip_final_snapshot, !local.is_production)

  # ---------------------------------------------------------------------------
  # Resolved engine versions
  # ---------------------------------------------------------------------------
  db_engine_version = var.blueprint_config.database.engine == "aurora-postgresql" ? (
    coalesce(var.blueprint_config.database.engine_version, var.resolved_versions.aurora_postgresql)
  ) : (
    coalesce(var.blueprint_config.database.engine_version, var.resolved_versions.aurora_mysql)
  )

  # ---------------------------------------------------------------------------
  # Availability zones - default to 3 AZs if not specified
  # ---------------------------------------------------------------------------
  azs = length(var.blueprint_config.networking.azs) > 0 ? var.blueprint_config.networking.azs : [
    "${var.context.region}a",
    "${var.context.region}b",
    "${var.context.region}c",
  ]

  # ---------------------------------------------------------------------------
  # Compute type flag for conditional module selection
  # ---------------------------------------------------------------------------
  use_ecs = var.blueprint_config.compute.type == "ecs-fargate"
  use_eks = var.blueprint_config.compute.type == "eks"
}
