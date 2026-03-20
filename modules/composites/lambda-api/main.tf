# =============================================================================
# TerraForge Composite Module: lambda-api
#
# Creates a Lambda function with API Gateway (REST) integration, IAM role,
# and CloudWatch log group.
#
# LocalStack Compatibility:
#   - Lambda: Fully supported
#   - API Gateway: Fully supported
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
# Lambda IAM Role
# -----------------------------------------------------------------------------
resource "aws_iam_role" "lambda" {
  count = var.feature_flags.enabled ? 1 : 0

  name = "${local.function_name}-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "lambda_basic" {
  count = var.feature_flags.enabled ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.lambda[0].name
}

resource "aws_iam_role_policy_attachment" "lambda_xray" {
  count = var.feature_flags.enabled && var.feature_flags.enable_xray_tracing ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
  role       = aws_iam_role.lambda[0].name
}

# -----------------------------------------------------------------------------
# CloudWatch Log Group
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "lambda" {
  count = var.feature_flags.enabled ? 1 : 0

  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = var.feature_flags.log_retention_days

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Placeholder deployment package
# A minimal zip archive for initial deployment. Replace with actual code via
# CI/CD pipeline or by setting source_path / s3_bucket+s3_key.
# -----------------------------------------------------------------------------
data "archive_file" "placeholder" {
  count = var.feature_flags.enabled && var.lambda_config.source_path == "" && var.lambda_config.s3_bucket == "" ? 1 : 0

  type        = "zip"
  output_path = "${path.module}/.terraform/tmp/${local.function_name}-placeholder.zip"

  source {
    content  = <<-EOF
      def handler(event, context):
          return {
              "statusCode": 200,
              "body": "TerraForge lambda-api placeholder. Deploy your code via CI/CD."
          }
    EOF
    filename = "index.py"
  }
}

# -----------------------------------------------------------------------------
# Lambda Function
# -----------------------------------------------------------------------------
resource "aws_lambda_function" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  function_name = local.function_name
  role          = aws_iam_role.lambda[0].arn
  runtime       = var.lambda_config.runtime
  handler       = var.lambda_config.handler
  memory_size   = var.lambda_config.memory_size
  timeout       = var.lambda_config.timeout

  # Source code: prefer S3, then local path, then placeholder
  filename         = var.lambda_config.s3_bucket == "" ? (var.lambda_config.source_path != "" ? var.lambda_config.source_path : data.archive_file.placeholder[0].output_path) : null
  source_code_hash = var.lambda_config.s3_bucket == "" ? (var.lambda_config.source_path != "" ? filebase64sha256(var.lambda_config.source_path) : data.archive_file.placeholder[0].output_base64sha256) : null
  s3_bucket        = var.lambda_config.s3_bucket != "" ? var.lambda_config.s3_bucket : null
  s3_key           = var.lambda_config.s3_key != "" ? var.lambda_config.s3_key : null

  reserved_concurrent_executions = var.feature_flags.enable_reserved_concurrency ? var.feature_flags.reserved_concurrency : -1

  dynamic "environment" {
    for_each = length(var.lambda_config.environment_variables) > 0 ? [1] : []
    content {
      variables = var.lambda_config.environment_variables
    }
  }

  dynamic "tracing_config" {
    for_each = var.feature_flags.enable_xray_tracing ? [1] : []
    content {
      mode = "Active"
    }
  }

  tags = local.common_tags

  depends_on = [
    aws_cloudwatch_log_group.lambda,
    aws_iam_role_policy_attachment.lambda_basic,
  ]
}

# -----------------------------------------------------------------------------
# API Gateway (REST)
# -----------------------------------------------------------------------------
resource "aws_api_gateway_rest_api" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name        = local.api_gateway_name
  description = "API Gateway for ${local.function_name}"

  endpoint_configuration {
    types = ["REGIONAL"]
  }

  tags = local.common_tags
}

# Proxy resource to forward all requests to Lambda
resource "aws_api_gateway_resource" "proxy" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id
  parent_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  path_part   = "{proxy+}"
}

# ANY method on proxy resource
resource "aws_api_gateway_method" "proxy" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = aws_api_gateway_resource.proxy[0].id
  http_method   = "ANY"
  authorization = var.feature_flags.enable_api_key ? "NONE" : "NONE"
  api_key_required = var.feature_flags.enable_api_key
}

resource "aws_api_gateway_integration" "proxy" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id             = aws_api_gateway_rest_api.this[0].id
  resource_id             = aws_api_gateway_resource.proxy[0].id
  http_method             = aws_api_gateway_method.proxy[0].http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.this[0].invoke_arn
}

# ANY method on root resource
resource "aws_api_gateway_method" "root" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  resource_id   = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method   = "ANY"
  authorization = "NONE"
  api_key_required = var.feature_flags.enable_api_key
}

resource "aws_api_gateway_integration" "root" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id             = aws_api_gateway_rest_api.this[0].id
  resource_id             = aws_api_gateway_rest_api.this[0].root_resource_id
  http_method             = aws_api_gateway_method.root[0].http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.this[0].invoke_arn
}

# -----------------------------------------------------------------------------
# API Gateway Deployment & Stage
# -----------------------------------------------------------------------------
resource "aws_api_gateway_deployment" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  rest_api_id = aws_api_gateway_rest_api.this[0].id

  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_resource.proxy[0].id,
      aws_api_gateway_method.proxy[0].id,
      aws_api_gateway_integration.proxy[0].id,
      aws_api_gateway_method.root[0].id,
      aws_api_gateway_integration.root[0].id,
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  deployment_id = aws_api_gateway_deployment.this[0].id
  rest_api_id   = aws_api_gateway_rest_api.this[0].id
  stage_name    = local.stage_name

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Lambda Permission for API Gateway
# -----------------------------------------------------------------------------
resource "aws_lambda_permission" "api_gw" {
  count = var.feature_flags.enabled ? 1 : 0

  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this[0].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.this[0].execution_arn}/*/*"
}
