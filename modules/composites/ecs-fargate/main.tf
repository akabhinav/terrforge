# =============================================================================
# TerraForge Composite Module: ecs-fargate
#
# Creates a production-ready ECS Fargate service with ALB, task definition,
# IAM roles, and CloudWatch logging.
#
# LocalStack Compatibility:
#   - ECS: Supported in LocalStack Pro
#   - ALB: Supported in LocalStack Pro
#   - IAM: Fully supported
#   - CloudWatch Logs: Fully supported
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

# -----------------------------------------------------------------------------
# ECS Cluster
# -----------------------------------------------------------------------------
resource "aws_ecs_cluster" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name = "${local.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = local.common_tags
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  cluster_name = aws_ecs_cluster.this[0].name

  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    base              = 1
    weight            = 1
    capacity_provider = "FARGATE"
  }
}

# -----------------------------------------------------------------------------
# CloudWatch Log Groups (one per container)
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "containers" {
  for_each = var.feature_flags.enabled ? { for c in var.ecs_config.containers : c.name => c } : {}

  name              = "/ecs/${local.service_name}/${each.key}"
  retention_in_days = 30

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Task Execution Role (used by ECS agent to pull images, push logs)
# -----------------------------------------------------------------------------
resource "aws_iam_role" "execution" {
  count = var.feature_flags.enabled ? 1 : 0

  name = "${local.service_name}-execution-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "execution" {
  count = var.feature_flags.enabled ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
  role       = aws_iam_role.execution[0].name
}

# -----------------------------------------------------------------------------
# Task Role (used by application containers)
# -----------------------------------------------------------------------------
resource "aws_iam_role" "task" {
  count = var.feature_flags.enabled ? 1 : 0

  name = "${local.service_name}-task-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

# Allow ECS Exec (SSM) if enabled
resource "aws_iam_role_policy" "task_exec_command" {
  count = var.feature_flags.enabled && var.ecs_config.enable_execute_command ? 1 : 0

  name = "${local.service_name}-exec-command"
  role = aws_iam_role.task[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = [
          "ssmmessages:CreateControlChannel",
          "ssmmessages:CreateDataChannel",
          "ssmmessages:OpenControlChannel",
          "ssmmessages:OpenDataChannel"
        ]
        Effect   = "Allow"
        Resource = "*"
      }
    ]
  })
}

# -----------------------------------------------------------------------------
# Task Definition
# -----------------------------------------------------------------------------
resource "aws_ecs_task_definition" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  family                   = local.service_name
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = tostring(local.total_cpu)
  memory                   = tostring(local.total_memory)
  execution_role_arn       = aws_iam_role.execution[0].arn
  task_role_arn            = aws_iam_role.task[0].arn

  container_definitions = jsonencode(local.container_definitions)

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# ALB Security Group
# -----------------------------------------------------------------------------
resource "aws_security_group" "alb" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  name_prefix = "${local.service_name}-alb-sg-"
  description = "Security group for ALB fronting ${local.service_name}"
  vpc_id      = var.vpc_id

  tags = merge(local.common_tags, {
    Name = "${local.service_name}-alb-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group_rule" "alb_ingress_http" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  type              = "ingress"
  from_port         = 80
  to_port           = 80
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.alb[0].id
  description       = "Allow HTTP from anywhere"
}

resource "aws_security_group_rule" "alb_ingress_https" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  type              = "ingress"
  from_port         = 443
  to_port           = 443
  protocol          = "tcp"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.alb[0].id
  description       = "Allow HTTPS from anywhere"
}

resource "aws_security_group_rule" "alb_egress" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.alb[0].id
  description       = "Allow all outbound"
}

# -----------------------------------------------------------------------------
# Task Security Group
# -----------------------------------------------------------------------------
resource "aws_security_group" "task" {
  count = var.feature_flags.enabled ? 1 : 0

  name_prefix = "${local.service_name}-task-sg-"
  description = "Security group for ECS tasks in ${local.service_name}"
  vpc_id      = var.vpc_id

  tags = merge(local.common_tags, {
    Name = "${local.service_name}-task-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group_rule" "task_ingress_alb" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb && local.primary_container.port != null ? 1 : 0

  type                     = "ingress"
  from_port                = local.primary_container.port
  to_port                  = local.primary_container.port
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb[0].id
  security_group_id        = aws_security_group.task[0].id
  description              = "Allow traffic from ALB to task"
}

resource "aws_security_group_rule" "task_egress" {
  count = var.feature_flags.enabled ? 1 : 0

  type              = "egress"
  from_port         = 0
  to_port           = 0
  protocol          = "-1"
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = aws_security_group.task[0].id
  description       = "Allow all outbound from tasks"
}

# -----------------------------------------------------------------------------
# Application Load Balancer
# -----------------------------------------------------------------------------
resource "aws_lb" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  name               = "${local.service_name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb[0].id]
  subnets            = length(var.public_subnet_ids) > 0 ? var.public_subnet_ids : var.subnet_ids

  enable_deletion_protection = false
  drop_invalid_header_fields = true

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Target Group
# -----------------------------------------------------------------------------
resource "aws_lb_target_group" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  name        = "${local.service_name}-tg"
  port        = local.primary_container.port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"

  health_check {
    enabled             = true
    healthy_threshold   = 3
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    path                = coalesce(local.primary_container.health_check_path, "/")
    matcher             = "200-399"
  }

  deregistration_delay = 30

  tags = local.common_tags

  lifecycle {
    create_before_destroy = true
  }
}

# -----------------------------------------------------------------------------
# ALB Listener (HTTP)
# -----------------------------------------------------------------------------
resource "aws_lb_listener" "http" {
  count = var.feature_flags.enabled && var.feature_flags.enable_alb ? 1 : 0

  load_balancer_arn = aws_lb.this[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# ECS Service
# -----------------------------------------------------------------------------
resource "aws_ecs_service" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name            = local.service_name
  cluster         = aws_ecs_cluster.this[0].id
  task_definition = aws_ecs_task_definition.this[0].arn
  desired_count   = var.ecs_config.desired_count
  launch_type     = "FARGATE"

  enable_execute_command = var.ecs_config.enable_execute_command

  deployment_maximum_percent         = var.ecs_config.deployment_config.maximum_percent
  deployment_minimum_healthy_percent = var.ecs_config.deployment_config.minimum_healthy_percent

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.task[0].id]
    assign_public_ip = var.feature_flags.assign_public_ip
  }

  dynamic "load_balancer" {
    for_each = var.feature_flags.enable_alb && local.primary_container.port != null ? [1] : []
    content {
      target_group_arn = aws_lb_target_group.this[0].arn
      container_name   = local.primary_container.name
      container_port   = local.primary_container.port
    }
  }

  tags = local.common_tags

  depends_on = [aws_lb_listener.http]

  lifecycle {
    ignore_changes = [desired_count]
  }
}

# -----------------------------------------------------------------------------
# Auto Scaling (optional)
# -----------------------------------------------------------------------------
resource "aws_appautoscaling_target" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_autoscaling ? 1 : 0

  max_capacity       = var.feature_flags.max_capacity
  min_capacity       = var.feature_flags.min_capacity
  resource_id        = "service/${aws_ecs_cluster.this[0].name}/${aws_ecs_service.this[0].name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "cpu" {
  count = var.feature_flags.enabled && var.feature_flags.enable_autoscaling ? 1 : 0

  name               = "${local.service_name}-cpu-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.this[0].resource_id
  scalable_dimension = aws_appautoscaling_target.this[0].scalable_dimension
  service_namespace  = aws_appautoscaling_target.this[0].service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = var.feature_flags.target_cpu_utilization
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
  }
}
