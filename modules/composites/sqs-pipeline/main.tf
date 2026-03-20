# =============================================================================
# TerraForge Composite Module: sqs-pipeline
#
# Creates an SQS queue with dead letter queue, Lambda consumer function,
# event source mapping, and properly scoped IAM roles.
#
# LocalStack Compatibility:
#   - SQS: Fully supported
#   - Lambda: Fully supported
#   - IAM: Fully supported
#   - KMS: Fully supported
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

# -----------------------------------------------------------------------------
# KMS Key for SQS Encryption
# -----------------------------------------------------------------------------
resource "aws_kms_key" "sqs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_encryption ? 1 : 0

  description             = "KMS key for SQS queue encryption - ${local.queue_name}"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowRootAccount"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action   = "kms:*"
        Resource = "*"
      },
      {
        Sid    = "AllowSQSService"
        Effect = "Allow"
        Principal = {
          Service = "sqs.amazonaws.com"
        }
        Action = [
          "kms:Decrypt",
          "kms:GenerateDataKey"
        ]
        Resource = "*"
      }
    ]
  })

  tags = merge(local.common_tags, {
    Name = "${local.queue_name}-sqs-encryption"
  })
}

resource "aws_kms_alias" "sqs" {
  count = var.feature_flags.enabled && var.feature_flags.enable_encryption ? 1 : 0

  name          = "alias/${local.queue_name}-sqs"
  target_key_id = aws_kms_key.sqs[0].key_id
}

# -----------------------------------------------------------------------------
# Dead Letter Queue
# -----------------------------------------------------------------------------
resource "aws_sqs_queue" "dlq" {
  count = var.feature_flags.enabled ? 1 : 0

  name = var.feature_flags.fifo_queue ? "${local.dlq_name}.fifo" : local.dlq_name

  message_retention_seconds = var.sqs_config.dlq_message_retention
  fifo_queue                = var.feature_flags.fifo_queue

  kms_master_key_id                 = var.feature_flags.enable_encryption ? aws_kms_key.sqs[0].key_id : null
  kms_data_key_reuse_period_seconds = var.feature_flags.enable_encryption ? 300 : null

  tags = merge(local.common_tags, {
    Name = local.dlq_name
  })
}

# -----------------------------------------------------------------------------
# SQS Queue
# -----------------------------------------------------------------------------
resource "aws_sqs_queue" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name = var.feature_flags.fifo_queue ? "${local.queue_name}.fifo" : local.queue_name

  visibility_timeout_seconds = var.sqs_config.visibility_timeout
  message_retention_seconds  = var.sqs_config.message_retention
  fifo_queue                 = var.feature_flags.fifo_queue
  content_based_deduplication = var.feature_flags.fifo_queue ? var.feature_flags.enable_content_dedup : null

  kms_master_key_id                 = var.feature_flags.enable_encryption ? aws_kms_key.sqs[0].key_id : null
  kms_data_key_reuse_period_seconds = var.feature_flags.enable_encryption ? 300 : null

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq[0].arn
    maxReceiveCount     = var.sqs_config.max_receive_count
  })

  tags = merge(local.common_tags, {
    Name = local.queue_name
  })
}

# -----------------------------------------------------------------------------
# Lambda IAM Role
# -----------------------------------------------------------------------------
resource "aws_iam_role" "consumer" {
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

resource "aws_iam_role_policy_attachment" "consumer_basic" {
  count = var.feature_flags.enabled ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
  role       = aws_iam_role.consumer[0].name
}

# SQS permissions for the Lambda consumer
resource "aws_iam_role_policy" "consumer_sqs" {
  count = var.feature_flags.enabled ? 1 : 0

  name = "${local.function_name}-sqs-policy"
  role = aws_iam_role.consumer[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Action = [
            "sqs:ReceiveMessage",
            "sqs:DeleteMessage",
            "sqs:GetQueueAttributes",
            "sqs:ChangeMessageVisibility"
          ]
          Effect   = "Allow"
          Resource = aws_sqs_queue.this[0].arn
        },
        {
          Action = [
            "sqs:SendMessage"
          ]
          Effect   = "Allow"
          Resource = aws_sqs_queue.dlq[0].arn
        }
      ],
      var.feature_flags.enable_encryption ? [
        {
          Action = [
            "kms:Decrypt",
            "kms:GenerateDataKey"
          ]
          Effect   = "Allow"
          Resource = aws_kms_key.sqs[0].arn
        }
      ] : []
    )
  })
}

# X-Ray tracing permissions
resource "aws_iam_role_policy_attachment" "consumer_xray" {
  count = var.feature_flags.enabled && var.feature_flags.enable_xray_tracing ? 1 : 0

  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
  role       = aws_iam_role.consumer[0].name
}

# -----------------------------------------------------------------------------
# CloudWatch Log Group
# -----------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "consumer" {
  count = var.feature_flags.enabled ? 1 : 0

  name              = "/aws/lambda/${local.function_name}"
  retention_in_days = var.feature_flags.log_retention_days

  tags = local.common_tags
}

# -----------------------------------------------------------------------------
# Placeholder deployment package
# -----------------------------------------------------------------------------
data "archive_file" "placeholder" {
  count = var.feature_flags.enabled && var.sqs_config.source_path == "" && var.sqs_config.s3_bucket == "" ? 1 : 0

  type        = "zip"
  output_path = "${path.module}/.terraform/tmp/${local.function_name}-placeholder.zip"

  source {
    content  = <<-EOF
      import json

      def handler(event, context):
          for record in event.get("Records", []):
              body = record.get("body", "")
              print(f"Processing message: {body}")
          return {"statusCode": 200, "processed": len(event.get("Records", []))}
    EOF
    filename = "index.py"
  }
}

# -----------------------------------------------------------------------------
# Lambda Function (Consumer)
# -----------------------------------------------------------------------------
resource "aws_lambda_function" "consumer" {
  count = var.feature_flags.enabled ? 1 : 0

  function_name = local.function_name
  role          = aws_iam_role.consumer[0].arn
  runtime       = var.sqs_config.lambda_runtime
  handler       = var.sqs_config.lambda_handler
  memory_size   = var.sqs_config.lambda_memory
  timeout       = var.sqs_config.lambda_timeout

  filename         = var.sqs_config.s3_bucket == "" ? (var.sqs_config.source_path != "" ? var.sqs_config.source_path : data.archive_file.placeholder[0].output_path) : null
  source_code_hash = var.sqs_config.s3_bucket == "" ? (var.sqs_config.source_path != "" ? filebase64sha256(var.sqs_config.source_path) : data.archive_file.placeholder[0].output_base64sha256) : null
  s3_bucket        = var.sqs_config.s3_bucket != "" ? var.sqs_config.s3_bucket : null
  s3_key           = var.sqs_config.s3_key != "" ? var.sqs_config.s3_key : null

  environment {
    variables = {
      QUEUE_URL   = aws_sqs_queue.this[0].url
      DLQ_URL     = aws_sqs_queue.dlq[0].url
      ENVIRONMENT = var.context.environment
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
    aws_cloudwatch_log_group.consumer,
    aws_iam_role_policy_attachment.consumer_basic,
    aws_iam_role_policy.consumer_sqs,
  ]
}

# -----------------------------------------------------------------------------
# Lambda Event Source Mapping (SQS -> Lambda)
# -----------------------------------------------------------------------------
resource "aws_lambda_event_source_mapping" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  event_source_arn                   = aws_sqs_queue.this[0].arn
  function_name                      = aws_lambda_function.consumer[0].arn
  batch_size                         = var.sqs_config.batch_size
  maximum_batching_window_in_seconds = var.feature_flags.max_batching_window
  enabled                            = true

  function_response_types = ["ReportBatchItemFailures"]
}
