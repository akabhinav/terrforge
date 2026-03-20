# =============================================================================
# TerraForge Blueprint: event-driven
# Main Module - Wires Together VPC, SQS, Lambda, DynamoDB, and API Gateway
# =============================================================================
#
# Architecture:
#   ┌──────────────┐     ┌──────────────┐     ┌───────────────┐
#   │ API Gateway   │────▶│   Lambda     │────▶│   DynamoDB    │
#   │ (HTTP trigger)│     │  (Handlers)  │     │   (Tables)    │
#   └──────────────┘     └──────┬───────┘     └───────────────┘
#                               │  ▲
#                          push │  │ consume
#                               ▼  │
#                        ┌──────────────┐
#                        │  SQS Queues  │
#                        │  (Pipeline)  │
#                        └──────────────┘
#
# Data flow:
#   1. HTTP requests → API Gateway → Lambda handlers → DynamoDB
#   2. Lambda handlers → SQS queues (async work)
#   3. SQS queues → Lambda consumers → DynamoDB (background processing)
#   4. DynamoDB streams → Lambda (change data capture, optional)
# =============================================================================

# -----------------------------------------------------------------------------
# Layer 1: Networking (Optional)
# VPC is only created when Lambda functions need VPC access (e.g., for
# connecting to RDS or other VPC-bound resources).
# -----------------------------------------------------------------------------
module "vpc" {
  source = "../../composites/vpc-standard"
  count  = local.deploy_in_vpc ? 1 : 0

  context = var.context

  vpc_config = {
    cidr_block         = local.vpc_cidr
    azs                = local.azs
    enable_nat_gateway = true
    single_nat_gateway = var.blueprint_config.networking.single_nat_gateway
    enable_dns_hostnames = true
    enable_dns_support   = true
  }
}

# -----------------------------------------------------------------------------
# Layer 2: Message Queues - SQS Pipelines
# Each queue is created with its own dead-letter queue (DLQ) for failed
# messages. Queue outputs (ARN, URL) are wired to Lambda event source mappings.
# -----------------------------------------------------------------------------
module "queues" {
  source   = "../../composites/sqs-pipeline"
  for_each = var.blueprint_config.queues

  context = var.context

  sqs_config = {
    name                       = "${local.name_prefix}-${each.key}"
    delay_seconds              = each.value.delay_seconds
    max_message_size           = each.value.max_message_size
    message_retention_seconds  = each.value.message_retention_seconds
    visibility_timeout_seconds = coalesce(each.value.visibility_timeout_seconds, var.resolved_sizes.sqs.visibility_timeout_seconds)
    receive_wait_time_seconds  = each.value.receive_wait_time_seconds
    max_receive_count          = each.value.max_receive_count
    enable_dlq                 = each.value.enable_dlq
    fifo                       = each.value.fifo
    content_based_dedup        = each.value.content_based_dedup
  }
}

# -----------------------------------------------------------------------------
# Layer 3a: Lambda Consumers - Queue Processors
# Each SQS queue gets a dedicated Lambda consumer. The consumer's IAM role
# is granted sqs:ReceiveMessage, sqs:DeleteMessage on its source queue,
# and dynamodb:* on the configured tables.
# -----------------------------------------------------------------------------
module "queue_consumers" {
  source   = "../../composites/lambda-api"
  for_each = { for k, v in var.blueprint_config.queues : k => v if v.consumer != null }

  context = var.context

  lambda_config = {
    function_name = "${local.name_prefix}-consumer-${each.key}"
    handler       = each.value.consumer.handler
    runtime       = each.value.consumer.runtime
    timeout       = each.value.consumer.timeout
    memory_size   = coalesce(each.value.consumer.memory_size, local.lambda_default_memory)
    source_path   = each.value.consumer.source_path

    environment_variables = merge(
      each.value.consumer.environment,
      {
        QUEUE_URL    = module.queues[each.key].queue_url
        QUEUE_ARN    = module.queues[each.key].queue_arn
        ENVIRONMENT  = var.context.environment
      },
      # Inject all DynamoDB table names as environment variables
      { for table_name, table in module.tables :
        "TABLE_${upper(replace(table_name, "-", "_"))}" => table.table_name
      }
    )

    # Wire SQS → Lambda event source mapping
    event_source_mapping = {
      sqs = {
        event_source_arn = module.queues[each.key].queue_arn
        batch_size       = each.value.consumer.batch_size
        batch_window     = each.value.consumer.batch_window
      }
    }

    reserved_concurrent_executions = each.value.consumer.concurrency

    # Wire VPC configuration if deploying in VPC
    vpc_config = local.deploy_in_vpc ? {
      subnet_ids         = module.vpc[0].private_subnet_ids
      security_group_ids = [module.vpc[0].default_security_group_id]
    } : null

    enable_xray_tracing    = var.feature_flags.enable_xray_tracing
    enable_lambda_insights = var.feature_flags.enable_lambda_insights
  }
}

# -----------------------------------------------------------------------------
# Layer 3b: API Gateway + Lambda Handlers
# HTTP API Gateway routes incoming requests to Lambda functions.
# Each route gets its own Lambda handler with appropriate IAM permissions.
# -----------------------------------------------------------------------------
module "api_handlers" {
  source   = "../../composites/lambda-api"
  for_each = try(var.blueprint_config.api.enabled, true) ? try(var.blueprint_config.api.routes, {}) : {}

  context = var.context

  lambda_config = {
    function_name = "${local.name_prefix}-api-${each.key}"
    handler       = each.value.handler
    runtime       = each.value.runtime
    timeout       = each.value.timeout
    memory_size   = coalesce(each.value.memory_size, local.lambda_default_memory)
    source_path   = each.value.source_path

    environment_variables = merge(
      each.value.environment,
      {
        ENVIRONMENT = var.context.environment
      },
      # Inject SQS queue URLs for async dispatch
      { for queue_name, queue in module.queues :
        "QUEUE_URL_${upper(replace(queue_name, "-", "_"))}" => queue.queue_url
      },
      # Inject DynamoDB table names
      { for table_name, table in module.tables :
        "TABLE_${upper(replace(table_name, "-", "_"))}" => table.table_name
      }
    )

    # Wire VPC configuration if deploying in VPC
    vpc_config = local.deploy_in_vpc ? {
      subnet_ids         = module.vpc[0].private_subnet_ids
      security_group_ids = [module.vpc[0].default_security_group_id]
    } : null

    enable_xray_tracing    = var.feature_flags.enable_xray_tracing
    enable_lambda_insights = var.feature_flags.enable_lambda_insights
  }
}

# -----------------------------------------------------------------------------
# API Gateway HTTP API
# Provides the HTTP endpoint that routes to Lambda handlers.
# Created only when api.enabled = true and routes are defined.
# -----------------------------------------------------------------------------
resource "aws_apigatewayv2_api" "this" {
  count = try(var.blueprint_config.api.enabled, true) && length(try(var.blueprint_config.api.routes, {})) > 0 ? 1 : 0

  name          = "${local.name_prefix}-${var.blueprint_config.api.name}"
  protocol_type = "HTTP"
  description   = var.blueprint_config.api.description

  cors_configuration {
    allow_origins = try(var.blueprint_config.api.cors.allow_origins, ["*"])
    allow_methods = try(var.blueprint_config.api.cors.allow_methods, ["GET", "POST", "PUT", "DELETE", "OPTIONS"])
    allow_headers = try(var.blueprint_config.api.cors.allow_headers, ["Content-Type", "Authorization"])
    max_age       = try(var.blueprint_config.api.cors.max_age, 3600)
  }

  tags = local.common_tags
}

resource "aws_apigatewayv2_stage" "this" {
  count = try(var.blueprint_config.api.enabled, true) && length(try(var.blueprint_config.api.routes, {})) > 0 ? 1 : 0

  api_id      = aws_apigatewayv2_api.this[0].id
  name        = local.api_stage_name
  auto_deploy = true

  dynamic "access_log_settings" {
    for_each = var.feature_flags.enable_api_access_logs ? [1] : []
    content {
      destination_arn = aws_cloudwatch_log_group.api_logs[0].arn
    }
  }

  tags = local.common_tags
}

resource "aws_cloudwatch_log_group" "api_logs" {
  count             = var.feature_flags.enable_api_access_logs && try(var.blueprint_config.api.enabled, true) ? 1 : 0
  name              = "/aws/apigateway/${local.name_prefix}"
  retention_in_days = local.is_production ? 90 : 14
  tags              = local.common_tags
}

# API Gateway integrations - wire each route to its Lambda handler
resource "aws_apigatewayv2_integration" "handlers" {
  for_each = try(var.blueprint_config.api.enabled, true) ? try(var.blueprint_config.api.routes, {}) : {}

  api_id                 = aws_apigatewayv2_api.this[0].id
  integration_type       = "AWS_PROXY"
  integration_uri        = module.api_handlers[each.key].function_invoke_arn
  payload_format_version = "2.0"
}

resource "aws_apigatewayv2_route" "handlers" {
  for_each = try(var.blueprint_config.api.enabled, true) ? try(var.blueprint_config.api.routes, {}) : {}

  api_id    = aws_apigatewayv2_api.this[0].id
  route_key = "${each.value.method} /${each.key}"
  target    = "integrations/${aws_apigatewayv2_integration.handlers[each.key].id}"
}

# Lambda permissions for API Gateway invocation
resource "aws_lambda_permission" "api_gateway" {
  for_each = try(var.blueprint_config.api.enabled, true) ? try(var.blueprint_config.api.routes, {}) : {}

  statement_id  = "AllowAPIGatewayInvoke-${each.key}"
  action        = "lambda:InvokeFunction"
  function_name = module.api_handlers[each.key].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.this[0].execution_arn}/*/*"
}

# -----------------------------------------------------------------------------
# Layer 4: DynamoDB Tables
# Provides persistent storage for the event-driven application.
# Table names are injected into all Lambda functions as environment variables.
# -----------------------------------------------------------------------------
module "tables" {
  source   = "../../composites/dynamodb-table"
  for_each = try(var.blueprint_config.database.tables, {})

  context = var.context

  dynamodb_config = {
    table_name     = "${local.name_prefix}-${each.key}"
    hash_key       = each.value.hash_key
    range_key      = each.value.range_key
    billing_mode   = coalesce(each.value.billing_mode, local.dynamodb_billing_mode)
    read_capacity  = each.value.read_capacity
    write_capacity = each.value.write_capacity
    attributes     = each.value.attributes

    global_secondary_indexes = each.value.global_secondary_indexes
    enable_ttl               = each.value.enable_ttl
    ttl_attribute            = each.value.ttl_attribute
    stream_enabled           = each.value.stream_enabled
    stream_view_type         = each.value.stream_view_type

    enable_point_in_time_recovery = local.is_production
  }
}
