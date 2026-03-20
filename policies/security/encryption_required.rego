# Policy: Encryption Required
#
# Ensures all data-storing resources have encryption enabled at rest.
# Covers S3, RDS, EBS, EFS, DynamoDB, SQS, SNS, and CloudWatch Logs.
# Unencrypted data at rest is a critical security vulnerability and
# violates most compliance frameworks.

package terraforge.security

import rego.v1

# Deny S3 buckets without server-side encryption configuration.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_server_side_encryption_configuration"
	rules := resource.values.rule
	some rule in rules
	not rule.apply_server_side_encryption_by_default

	msg := sprintf(
		"S3 encryption configuration '%s' must have apply_server_side_encryption_by_default set.",
		[resource.address],
	)
}

# Deny S3 buckets that have no server-side encryption configuration resource at all.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket"
	bucket_name := resource.values.bucket

	not has_s3_encryption(bucket_name)

	msg := sprintf(
		"S3 bucket '%s' does not have a server-side encryption configuration. "+
		"All S3 buckets must be encrypted at rest.",
		[bucket_name],
	)
}

# Deny RDS instances without storage encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	resource.values.storage_encrypted != true

	msg := sprintf(
		"RDS instance '%s' must have storage_encrypted set to true. "+
		"All RDS instances require encryption at rest.",
		[resource.address],
	)
}

# Deny RDS clusters without storage encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_rds_cluster"
	resource.values.storage_encrypted != true

	msg := sprintf(
		"RDS cluster '%s' must have storage_encrypted set to true.",
		[resource.address],
	)
}

# Deny EBS volumes without encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_ebs_volume"
	resource.values.encrypted != true

	msg := sprintf(
		"EBS volume '%s' must have encrypted set to true. "+
		"All EBS volumes require encryption at rest.",
		[resource.address],
	)
}

# Deny EFS file systems without encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_efs_file_system"
	resource.values.encrypted != true

	msg := sprintf(
		"EFS file system '%s' must have encrypted set to true. "+
		"All EFS file systems require encryption at rest.",
		[resource.address],
	)
}

# Deny DynamoDB tables without server-side encryption using a CMK.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_dynamodb_table"
	not has_dynamodb_encryption(resource)

	msg := sprintf(
		"DynamoDB table '%s' must have server_side_encryption enabled. "+
		"All DynamoDB tables require encryption at rest with a CMK.",
		[resource.address],
	)
}

# Deny SQS queues without KMS encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_sqs_queue"
	not resource.values.kms_master_key_id
	not resource.values.sqs_managed_sse_enabled

	msg := sprintf(
		"SQS queue '%s' must have kms_master_key_id or sqs_managed_sse_enabled set. "+
		"All SQS queues require encryption at rest.",
		[resource.address],
	)
}

# Deny SNS topics without KMS encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_sns_topic"
	not resource.values.kms_master_key_id

	msg := sprintf(
		"SNS topic '%s' must have kms_master_key_id set. "+
		"All SNS topics require encryption at rest.",
		[resource.address],
	)
}

# Deny CloudWatch Log Groups without KMS encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudwatch_log_group"
	not resource.values.kms_key_id

	msg := sprintf(
		"CloudWatch Log Group '%s' must have kms_key_id set. "+
		"All CloudWatch Log Groups require encryption at rest.",
		[resource.address],
	)
}

# Helper: check if an S3 bucket has an encryption configuration resource.
has_s3_encryption(bucket_name) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_server_side_encryption_configuration"
	resource.values.bucket == bucket_name
}

# Helper: check if a DynamoDB table has server-side encryption enabled.
has_dynamodb_encryption(resource) if {
	some sse in resource.values.server_side_encryption
	sse.enabled == true
}
