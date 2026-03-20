# Policy: SOC2 Compliance
#
# Enforces SOC2 Trust Service Criteria:
# - CC6: Logical and Physical Access Controls
# - CC7: System Operations (change tracking and monitoring)
# - CC8: Change Management
# - A1: Availability (audit logging and monitoring)

package terraforge.compliance

import rego.v1

# ---------------------------------------------------------------------------
# CC6: Access Controls - IAM and network restrictions
# ---------------------------------------------------------------------------

# Deny IAM users with console access but no MFA.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_user_login_profile"
	user_name := resource.values.user
	not has_mfa_device(user_name)

	msg := sprintf(
		"SOC2 CC6: IAM user '%s' has console access but no MFA device configured. "+
		"All console users must have MFA enabled.",
		[user_name],
	)
}

# Deny security groups with unrestricted ingress (0.0.0.0/0 on sensitive ports).
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_security_group_rule"
	resource.values.type == "ingress"
	some cidr in resource.values.cidr_blocks
	cidr == "0.0.0.0/0"
	sensitive_port(resource.values.from_port)

	msg := sprintf(
		"SOC2 CC6: Security group rule '%s' allows unrestricted ingress (0.0.0.0/0) "+
		"on sensitive port %d. Restrict access to specific CIDR ranges.",
		[resource.address, resource.values.from_port],
	)
}

# Deny IAM policies without conditions (no IP or MFA restriction).
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	has_admin_actions(statement)
	not statement.Condition

	msg := sprintf(
		"SOC2 CC6: IAM policy '%s' grants administrative actions without "+
		"conditions (e.g., MFA, IP restriction). Add appropriate conditions.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# CC7: System Operations - Monitoring and audit logging
# ---------------------------------------------------------------------------

# Deny AWS accounts without CloudTrail.
deny contains msg if {
	count(cloudtrail_resources) == 0
	count(input.planned_values.root_module.resources) > 0

	msg := "SOC2 CC7: No CloudTrail resource found. CloudTrail must be enabled for audit logging."
}

# Deny CloudTrail without CloudWatch Logs integration.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudtrail"
	not resource.values.cloud_watch_logs_group_arn

	msg := sprintf(
		"SOC2 CC7: CloudTrail '%s' must send logs to CloudWatch Logs "+
		"for real-time monitoring and alerting.",
		[resource.address],
	)
}

# Deny GuardDuty not being enabled when other resources exist.
deny contains msg if {
	count(guardduty_resources) == 0
	count(input.planned_values.root_module.resources) > 3

	msg := "SOC2 CC7: No GuardDuty detector found. GuardDuty should be enabled for threat detection."
}

# ---------------------------------------------------------------------------
# CC8: Change Management - Change tracking and version control
# ---------------------------------------------------------------------------

# Deny resources without the ManagedBy tag set to an IaC tool.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	is_taggable_type(resource.type)
	not resource.values.tags.ManagedBy

	msg := sprintf(
		"SOC2 CC8: Resource '%s' must have a 'ManagedBy' tag indicating "+
		"the IaC tool used for change management.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# A1: Availability - Audit logging
# ---------------------------------------------------------------------------

# Deny RDS instances without backup retention.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	resource.values.backup_retention_period < 7

	msg := sprintf(
		"SOC2 A1: RDS instance '%s' must have backup_retention_period of at "+
		"least 7 days. Current value: %d.",
		[resource.address, resource.values.backup_retention_period],
	)
}

# Deny S3 buckets without versioning.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_versioning"
	some vc in resource.values.versioning_configuration
	vc.status != "Enabled"

	msg := sprintf(
		"SOC2 A1: S3 bucket versioning '%s' must have status set to 'Enabled' "+
		"for data integrity and change tracking.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

cloudtrail_resources contains resource if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudtrail"
}

guardduty_resources contains resource if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_guardduty_detector"
}

# Ports considered sensitive for unrestricted access.
sensitive_port(port) if { port == 22 }    # SSH
sensitive_port(port) if { port == 3389 }  # RDP
sensitive_port(port) if { port == 3306 }  # MySQL
sensitive_port(port) if { port == 5432 }  # PostgreSQL
sensitive_port(port) if { port == 1433 }  # MSSQL
sensitive_port(port) if { port == 6379 }  # Redis
sensitive_port(port) if { port == 27017 } # MongoDB
sensitive_port(port) if { port == 9200 }  # Elasticsearch

has_mfa_device(user_name) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_virtual_mfa_device"
	resource.values.user == user_name
}

has_admin_actions(statement) if {
	statement.Action == "*"
}

has_admin_actions(statement) if {
	is_array(statement.Action)
	some action in statement.Action
	action == "*"
}

# Common taggable resource types for SOC2 change management check.
soc2_taggable_types := {
	"aws_instance", "aws_s3_bucket", "aws_db_instance", "aws_rds_cluster",
	"aws_lambda_function", "aws_eks_cluster", "aws_ecs_cluster",
	"aws_dynamodb_table", "aws_sqs_queue", "aws_sns_topic",
}

is_taggable_type(resource_type) if {
	resource_type in soc2_taggable_types
}
