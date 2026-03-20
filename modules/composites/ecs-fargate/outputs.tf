# =============================================================================
# TerraForge Composite Module: ecs-fargate
# Outputs - Standard Contract + Module-Specific
# =============================================================================

# -----------------------------------------------------------------------------
# Standard Module Contract Outputs
# -----------------------------------------------------------------------------
output "resource_ids" {
  description = "Map of resource identifiers created by this module."
  value = var.feature_flags.enabled ? {
    cluster_id        = aws_ecs_cluster.this[0].id
    service_id        = aws_ecs_service.this[0].id
    task_sg_id        = aws_security_group.task[0].id
    alb_id            = var.feature_flags.enable_alb ? aws_lb.this[0].id : null
    target_group_id   = var.feature_flags.enable_alb ? aws_lb_target_group.this[0].id : null
  } : {}
}

output "resource_arns" {
  description = "Map of resource ARNs created by this module."
  value = var.feature_flags.enabled ? {
    cluster_arn         = aws_ecs_cluster.this[0].arn
    service_arn         = aws_ecs_service.this[0].id
    task_definition_arn = aws_ecs_task_definition.this[0].arn
    execution_role_arn  = aws_iam_role.execution[0].arn
    task_role_arn       = aws_iam_role.task[0].arn
    alb_arn             = var.feature_flags.enable_alb ? aws_lb.this[0].arn : null
    target_group_arn    = var.feature_flags.enable_alb ? aws_lb_target_group.this[0].arn : null
  } : {}
}

output "endpoints" {
  description = "Map of service endpoints."
  value = var.feature_flags.enabled ? {
    alb_dns_name = var.feature_flags.enable_alb ? aws_lb.this[0].dns_name : null
    alb_url      = var.feature_flags.enable_alb ? "http://${aws_lb.this[0].dns_name}" : null
  } : {}
}

output "metadata" {
  description = "Module metadata for downstream consumers."
  value = {
    module        = "terrforge/composites/ecs-fargate"
    version       = "1.0.0"
    enabled       = var.feature_flags.enabled
    service_name  = var.feature_flags.enabled ? local.service_name : null
    desired_count = var.feature_flags.enabled ? var.ecs_config.desired_count : 0
  }
}

# -----------------------------------------------------------------------------
# Module-Specific Outputs
# -----------------------------------------------------------------------------
output "cluster_arn" {
  description = "The ARN of the ECS cluster."
  value       = var.feature_flags.enabled ? aws_ecs_cluster.this[0].arn : null
}

output "service_name" {
  description = "The name of the ECS service."
  value       = var.feature_flags.enabled ? aws_ecs_service.this[0].name : null
}

output "alb_dns_name" {
  description = "The DNS name of the Application Load Balancer."
  value       = var.feature_flags.enabled && var.feature_flags.enable_alb ? aws_lb.this[0].dns_name : null
}

output "alb_arn" {
  description = "The ARN of the Application Load Balancer."
  value       = var.feature_flags.enabled && var.feature_flags.enable_alb ? aws_lb.this[0].arn : null
}

output "target_group_arn" {
  description = "The ARN of the ALB target group."
  value       = var.feature_flags.enabled && var.feature_flags.enable_alb ? aws_lb_target_group.this[0].arn : null
}

output "task_definition_arn" {
  description = "The ARN of the task definition."
  value       = var.feature_flags.enabled ? aws_ecs_task_definition.this[0].arn : null
}
