# =============================================================================
# TerraForge Composite Module: dynamodb-table
#
# Creates a DynamoDB table with configurable key schema, GSIs, auto-scaling,
# point-in-time recovery, and KMS encryption.
#
# LocalStack Compatibility:
#   - DynamoDB: Fully supported
#   - KMS: Fully supported
#   - Application Auto Scaling: Supported in LocalStack Pro
#   - Use provider_override.tf for LocalStack endpoint configuration
# =============================================================================

# -----------------------------------------------------------------------------
# KMS Key for Encryption
# -----------------------------------------------------------------------------
resource "aws_kms_key" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_encryption ? 1 : 0

  description             = "KMS key for DynamoDB table ${local.table_name} encryption"
  deletion_window_in_days = 7
  enable_key_rotation     = true

  tags = merge(local.common_tags, {
    Name = "${local.table_name}-dynamodb-encryption"
  })
}

resource "aws_kms_alias" "this" {
  count = var.feature_flags.enabled && var.feature_flags.enable_encryption ? 1 : 0

  name          = "alias/${local.table_name}-dynamodb"
  target_key_id = aws_kms_key.this[0].key_id
}

# -----------------------------------------------------------------------------
# DynamoDB Table
# -----------------------------------------------------------------------------
resource "aws_dynamodb_table" "this" {
  count = var.feature_flags.enabled ? 1 : 0

  name         = local.table_name
  billing_mode = var.dynamodb_config.billing_mode
  hash_key     = var.dynamodb_config.hash_key
  range_key    = var.dynamodb_config.range_key != "" ? var.dynamodb_config.range_key : null

  read_capacity  = var.dynamodb_config.billing_mode == "PROVISIONED" ? var.dynamodb_config.read_capacity : null
  write_capacity = var.dynamodb_config.billing_mode == "PROVISIONED" ? var.dynamodb_config.write_capacity : null

  deletion_protection_enabled = var.feature_flags.enable_deletion_protection

  # Hash key attribute
  attribute {
    name = var.dynamodb_config.hash_key
    type = var.dynamodb_config.hash_key_type
  }

  # Range key attribute (optional)
  dynamic "attribute" {
    for_each = var.dynamodb_config.range_key != "" ? [1] : []
    content {
      name = var.dynamodb_config.range_key
      type = var.dynamodb_config.range_key_type
    }
  }

  # GSI key attributes
  dynamic "attribute" {
    for_each = { for gsi in var.dynamodb_config.gsi : gsi.hash_key => gsi.hash_key_type
      if gsi.hash_key != var.dynamodb_config.hash_key && gsi.hash_key != var.dynamodb_config.range_key
    }
    content {
      name = attribute.key
      type = attribute.value
    }
  }

  dynamic "attribute" {
    for_each = { for gsi in var.dynamodb_config.gsi : gsi.range_key => gsi.range_key_type
      if gsi.range_key != "" && gsi.range_key != var.dynamodb_config.hash_key && gsi.range_key != var.dynamodb_config.range_key && !contains([for g in var.dynamodb_config.gsi : g.hash_key], gsi.range_key)
    }
    content {
      name = attribute.key
      type = attribute.value
    }
  }

  # Global Secondary Indexes
  dynamic "global_secondary_index" {
    for_each = local.gsi_map
    content {
      name               = global_secondary_index.value.name
      hash_key           = global_secondary_index.value.hash_key
      range_key          = global_secondary_index.value.range_key != "" ? global_secondary_index.value.range_key : null
      projection_type    = global_secondary_index.value.projection_type
      non_key_attributes = global_secondary_index.value.projection_type == "INCLUDE" ? global_secondary_index.value.non_key_attributes : null
      read_capacity      = var.dynamodb_config.billing_mode == "PROVISIONED" ? global_secondary_index.value.read_capacity : null
      write_capacity     = var.dynamodb_config.billing_mode == "PROVISIONED" ? global_secondary_index.value.write_capacity : null
    }
  }

  # TTL configuration
  dynamic "ttl" {
    for_each = var.dynamodb_config.ttl_attribute != "" ? [1] : []
    content {
      attribute_name = var.dynamodb_config.ttl_attribute
      enabled        = true
    }
  }

  # Point-in-time recovery
  point_in_time_recovery {
    enabled = var.dynamodb_config.enable_pitr
  }

  # Server-side encryption with KMS
  server_side_encryption {
    enabled     = var.feature_flags.enable_encryption
    kms_key_arn = var.feature_flags.enable_encryption ? aws_kms_key.this[0].arn : null
  }

  # DynamoDB Streams
  stream_enabled   = var.dynamodb_config.stream_enabled
  stream_view_type = var.dynamodb_config.stream_enabled ? var.dynamodb_config.stream_view_type : null

  tags = merge(local.common_tags, {
    Name = local.table_name
  })

  lifecycle {
    ignore_changes = [
      read_capacity,
      write_capacity,
    ]
  }
}

# -----------------------------------------------------------------------------
# Auto Scaling - Read Capacity
# -----------------------------------------------------------------------------
resource "aws_appautoscaling_target" "read" {
  count = var.feature_flags.enabled && local.autoscaling_enabled ? 1 : 0

  max_capacity       = var.dynamodb_config.autoscaling_max_read
  min_capacity       = var.dynamodb_config.autoscaling_min_read
  resource_id        = "table/${aws_dynamodb_table.this[0].name}"
  scalable_dimension = "dynamodb:table:ReadCapacityUnits"
  service_namespace  = "dynamodb"
}

resource "aws_appautoscaling_policy" "read" {
  count = var.feature_flags.enabled && local.autoscaling_enabled ? 1 : 0

  name               = "${local.table_name}-read-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.read[0].resource_id
  scalable_dimension = aws_appautoscaling_target.read[0].scalable_dimension
  service_namespace  = aws_appautoscaling_target.read[0].service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "DynamoDBReadCapacityUtilization"
    }
    target_value       = var.dynamodb_config.target_utilization
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}

# -----------------------------------------------------------------------------
# Auto Scaling - Write Capacity
# -----------------------------------------------------------------------------
resource "aws_appautoscaling_target" "write" {
  count = var.feature_flags.enabled && local.autoscaling_enabled ? 1 : 0

  max_capacity       = var.dynamodb_config.autoscaling_max_write
  min_capacity       = var.dynamodb_config.autoscaling_min_write
  resource_id        = "table/${aws_dynamodb_table.this[0].name}"
  scalable_dimension = "dynamodb:table:WriteCapacityUnits"
  service_namespace  = "dynamodb"
}

resource "aws_appautoscaling_policy" "write" {
  count = var.feature_flags.enabled && local.autoscaling_enabled ? 1 : 0

  name               = "${local.table_name}-write-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.write[0].resource_id
  scalable_dimension = aws_appautoscaling_target.write[0].scalable_dimension
  service_namespace  = aws_appautoscaling_target.write[0].service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "DynamoDBWriteCapacityUtilization"
    }
    target_value       = var.dynamodb_config.target_utilization
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}

# -----------------------------------------------------------------------------
# Auto Scaling - GSI Read/Write Capacity
# -----------------------------------------------------------------------------
resource "aws_appautoscaling_target" "gsi_read" {
  for_each = var.feature_flags.enabled && local.autoscaling_enabled ? local.gsi_map : {}

  max_capacity       = var.dynamodb_config.autoscaling_max_read
  min_capacity       = var.dynamodb_config.autoscaling_min_read
  resource_id        = "table/${aws_dynamodb_table.this[0].name}/index/${each.key}"
  scalable_dimension = "dynamodb:index:ReadCapacityUnits"
  service_namespace  = "dynamodb"
}

resource "aws_appautoscaling_policy" "gsi_read" {
  for_each = var.feature_flags.enabled && local.autoscaling_enabled ? local.gsi_map : {}

  name               = "${local.table_name}-${each.key}-read-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.gsi_read[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.gsi_read[each.key].scalable_dimension
  service_namespace  = aws_appautoscaling_target.gsi_read[each.key].service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "DynamoDBReadCapacityUtilization"
    }
    target_value       = var.dynamodb_config.target_utilization
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}

resource "aws_appautoscaling_target" "gsi_write" {
  for_each = var.feature_flags.enabled && local.autoscaling_enabled ? local.gsi_map : {}

  max_capacity       = var.dynamodb_config.autoscaling_max_write
  min_capacity       = var.dynamodb_config.autoscaling_min_write
  resource_id        = "table/${aws_dynamodb_table.this[0].name}/index/${each.key}"
  scalable_dimension = "dynamodb:index:WriteCapacityUnits"
  service_namespace  = "dynamodb"
}

resource "aws_appautoscaling_policy" "gsi_write" {
  for_each = var.feature_flags.enabled && local.autoscaling_enabled ? local.gsi_map : {}

  name               = "${local.table_name}-${each.key}-write-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.gsi_write[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.gsi_write[each.key].scalable_dimension
  service_namespace  = aws_appautoscaling_target.gsi_write[each.key].service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "DynamoDBWriteCapacityUtilization"
    }
    target_value       = var.dynamodb_config.target_utilization
    scale_in_cooldown  = 60
    scale_out_cooldown = 60
  }
}
