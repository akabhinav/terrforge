# =============================================================================
# TerraForge Composite Module: ecs-fargate
# Local Values - Naming, Tagging, and Computed Values
# =============================================================================

locals {
  name_prefix = "${var.context.namespace}-${var.context.environment}-${var.context.name}"

  common_tags = merge(
    var.context.tags,
    {
      "terraform:module"    = "terrforge/composites/ecs-fargate"
      "terraform:managed"   = "true"
      "terrforge:namespace" = var.context.namespace
      "terrforge:env"       = var.context.environment
      "terrforge:name"      = var.context.name
    }
  )

  service_name = coalesce(var.ecs_config.service_name, "${local.name_prefix}-svc")

  # Total CPU and memory from all containers
  total_cpu    = sum([for c in var.ecs_config.containers : c.cpu])
  total_memory = sum([for c in var.ecs_config.containers : c.memory])

  # First container is assumed to be the primary (for health check / ALB target)
  primary_container = var.ecs_config.containers[0]

  # Build container definitions for the task definition
  container_definitions = [
    for c in var.ecs_config.containers : {
      name      = c.name
      image     = c.image
      cpu       = c.cpu
      memory    = c.memory
      essential = true
      portMappings = c.port != null ? [
        {
          containerPort = c.port
          hostPort      = c.port
          protocol      = "tcp"
        }
      ] : []
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = "/ecs/${local.service_name}/${c.name}"
          "awslogs-region"        = data.aws_region.current.name
          "awslogs-stream-prefix" = "ecs"
        }
      }
      healthCheck = c.health_check_path != null ? {
        command     = ["CMD-SHELL", "curl -f http://localhost:${c.port}${c.health_check_path} || exit 1"]
        interval    = 30
        timeout     = 5
        retries     = 3
        startPeriod = 60
      } : null
    }
  ]
}
