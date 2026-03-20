# Policy: Logging Required
#
# Requires logging for all services to support security monitoring,
# incident response, and compliance auditing. Covers:
# - CloudWatch Logs for compute and application logging
# - VPC Flow Logs for network traffic analysis
# - S3 Access Logs for data access auditing
# - RDS Audit Logs for database activity monitoring

package terraforge.compliance

import rego.v1

# ---------------------------------------------------------------------------
# CloudWatch Logs: Lambda and ECS must send logs to CloudWatch
# ---------------------------------------------------------------------------

# Deny Lambda functions without a CloudWatch log group.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_lambda_function"
	func_name := resource.values.function_name
	not has_lambda_log_group(func_name)

	msg := sprintf(
		"Lambda function '%s' must have an associated CloudWatch Log Group "+
		"(/aws/lambda/%s). All Lambda functions require logging.",
		[resource.address, func_name],
	)
}

# Deny ECS task definitions without a log configuration.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_ecs_task_definition"
	container_defs := json.unmarshal(resource.values.container_definitions)
	some container in container_defs
	not container.logConfiguration

	msg := sprintf(
		"ECS task definition '%s' has container '%s' without a logConfiguration. "+
		"All containers must send logs to CloudWatch or another log driver.",
		[resource.address, container.name],
	)
}

# ---------------------------------------------------------------------------
# VPC Flow Logs: All VPCs must have flow logs enabled
# ---------------------------------------------------------------------------

# Deny VPCs without an associated flow log.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_vpc"
	vpc_id := resource.values.id
	vpc_address := resource.address
	not has_vpc_flow_log(vpc_address)

	msg := sprintf(
		"VPC '%s' does not have VPC Flow Logs enabled. "+
		"All VPCs require flow logs for network traffic monitoring.",
		[resource.address],
	)
}

# Deny VPC flow logs that do not capture all traffic.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_flow_log"
	resource.values.traffic_type != "ALL"

	msg := sprintf(
		"VPC Flow Log '%s' must capture ALL traffic, not just '%s'. "+
		"Full traffic capture is required for security monitoring.",
		[resource.address, resource.values.traffic_type],
	)
}

# ---------------------------------------------------------------------------
# S3 Access Logs: All S3 buckets must have access logging
# ---------------------------------------------------------------------------

# Deny S3 buckets without access logging configured.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket"
	bucket_name := resource.values.bucket
	not has_s3_logging(bucket_name)

	msg := sprintf(
		"S3 bucket '%s' does not have access logging configured. "+
		"All S3 buckets must have server access logging enabled.",
		[bucket_name],
	)
}

# ---------------------------------------------------------------------------
# RDS Audit Logs: All RDS instances must have audit logging
# ---------------------------------------------------------------------------

# Deny RDS instances without enabled CloudWatch log exports.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	not resource.values.enabled_cloudwatch_logs_exports

	msg := sprintf(
		"RDS instance '%s' must have enabled_cloudwatch_logs_exports configured. "+
		"At minimum, 'audit' and 'error' logs should be exported.",
		[resource.address],
	)
}

# Deny RDS instances that export logs but do not include audit logs.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	exports := resource.values.enabled_cloudwatch_logs_exports
	is_array(exports)
	not array_contains(exports, "audit")

	msg := sprintf(
		"RDS instance '%s' must include 'audit' in enabled_cloudwatch_logs_exports. "+
		"Current exports: %v.",
		[resource.address, exports],
	)
}

# Deny RDS clusters without audit logging.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_rds_cluster"
	not resource.values.enabled_cloudwatch_logs_exports

	msg := sprintf(
		"RDS cluster '%s' must have enabled_cloudwatch_logs_exports configured.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# CloudWatch Log Group retention: logs must be retained
# ---------------------------------------------------------------------------

# Deny CloudWatch Log Groups without a retention policy.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudwatch_log_group"
	not resource.values.retention_in_days

	msg := sprintf(
		"CloudWatch Log Group '%s' must have retention_in_days set. "+
		"Logs must be retained for compliance (minimum 90 days recommended).",
		[resource.address],
	)
}

# Deny CloudWatch Log Groups with retention less than 90 days.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudwatch_log_group"
	resource.values.retention_in_days
	resource.values.retention_in_days < 90

	msg := sprintf(
		"CloudWatch Log Group '%s' retention is %d days, minimum 90 days required.",
		[resource.address, resource.values.retention_in_days],
	)
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

has_lambda_log_group(func_name) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudwatch_log_group"
	resource.values.name == sprintf("/aws/lambda/%s", [func_name])
}

has_vpc_flow_log(vpc_address) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_flow_log"
	contains(resource.values.vpc_id, vpc_address)
}

has_vpc_flow_log(vpc_address) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_flow_log"
	resource.values.resource_id
}

has_s3_logging(bucket_name) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_logging"
	resource.values.bucket == bucket_name
}

array_contains(arr, elem) if {
	some item in arr
	item == elem
}
