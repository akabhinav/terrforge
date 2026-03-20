# Test suite for TerraForge Policy Engine
#
# Tests each policy with compliant and non-compliant resource fixtures.
# Run with: opa test policies/ -v

package terraforge.test

import rego.v1

import data.terraforge.security
import data.terraforge.cost
import data.terraforge.compliance

# ==========================================================================
# Test Fixtures: Compliant Resources
# ==========================================================================

compliant_s3_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_s3_bucket.compliant",
		"type": "aws_s3_bucket",
		"values": {
			"bucket": "my-compliant-bucket",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_s3_bucket_public_access_block.compliant",
		"type": "aws_s3_bucket_public_access_block",
		"values": {
			"bucket": "my-compliant-bucket",
			"block_public_acls": true,
			"block_public_policy": true,
			"ignore_public_acls": true,
			"restrict_public_buckets": true,
		},
	},
	{
		"address": "aws_s3_bucket_server_side_encryption_configuration.compliant",
		"type": "aws_s3_bucket_server_side_encryption_configuration",
		"values": {
			"bucket": "my-compliant-bucket",
			"rule": [{"apply_server_side_encryption_by_default": {"sse_algorithm": "aws:kms"}}],
		},
	},
	{
		"address": "aws_s3_bucket_logging.compliant",
		"type": "aws_s3_bucket_logging",
		"values": {
			"bucket": "my-compliant-bucket",
			"target_bucket": "my-log-bucket",
			"target_prefix": "s3-access-logs/",
		},
	},
]}}}

noncompliant_s3_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_s3_bucket.noncompliant",
		"type": "aws_s3_bucket",
		"values": {
			"bucket": "my-public-bucket",
			"tags": {},
		},
	},
]}}}

noncompliant_s3_partial_block := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_s3_bucket.partial",
		"type": "aws_s3_bucket",
		"values": {
			"bucket": "my-partial-bucket",
			"tags": {},
		},
	},
	{
		"address": "aws_s3_bucket_public_access_block.partial",
		"type": "aws_s3_bucket_public_access_block",
		"values": {
			"bucket": "my-partial-bucket",
			"block_public_acls": true,
			"block_public_policy": false,
			"ignore_public_acls": true,
			"restrict_public_buckets": false,
		},
	},
]}}}

compliant_rds_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_db_instance.compliant",
		"type": "aws_db_instance",
		"values": {
			"storage_encrypted": true,
			"publicly_accessible": false,
			"ca_cert_identifier": "rds-ca-rsa2048-g1",
			"backup_retention_period": 14,
			"enabled_cloudwatch_logs_exports": ["audit", "error", "slowquery"],
			"instance_class": "db.m6i.large",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:cloudtrail",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_rds_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_db_instance.noncompliant",
		"type": "aws_db_instance",
		"values": {
			"storage_encrypted": false,
			"publicly_accessible": true,
			"backup_retention_period": 1,
			"instance_class": "db.m6i.large",
			"tags": {},
		},
	},
]}}}

compliant_ebs_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_ebs_volume.compliant",
		"type": "aws_ebs_volume",
		"values": {
			"encrypted": true,
			"availability_zone": "us-east-1a",
			"size": 100,
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_ebs_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_ebs_volume.noncompliant",
		"type": "aws_ebs_volume",
		"values": {
			"encrypted": false,
			"availability_zone": "us-east-1a",
			"size": 100,
			"tags": {},
		},
	},
]}}}

compliant_iam_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_iam_policy.compliant",
		"type": "aws_iam_policy",
		"values": {"policy": json.marshal({
			"Version": "2012-10-17",
			"Statement": [{
				"Effect": "Allow",
				"Action": ["s3:GetObject", "s3:PutObject"],
				"Resource": ["arn:aws:s3:::my-bucket/*"],
			}],
		})},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_iam_wildcard_actions := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_iam_policy.wildcard_actions",
		"type": "aws_iam_policy",
		"values": {"policy": json.marshal({
			"Version": "2012-10-17",
			"Statement": [{
				"Effect": "Allow",
				"Action": "*",
				"Resource": ["arn:aws:s3:::my-bucket/*"],
			}],
		})},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_iam_wildcard_resources := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_iam_policy.wildcard_resources",
		"type": "aws_iam_policy",
		"values": {"policy": json.marshal({
			"Version": "2012-10-17",
			"Statement": [{
				"Effect": "Allow",
				"Action": ["s3:GetObject"],
				"Resource": "*",
			}],
		})},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

compliant_ec2_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.compliant",
		"type": "aws_instance",
		"values": {
			"instance_type": "m6i.large",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_ec2_baremetal := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.baremetal",
		"type": "aws_instance",
		"values": {
			"instance_type": "m5.metal",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_ec2_bad_family := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.bad_family",
		"type": "aws_instance",
		"values": {
			"instance_type": "p4d.24xlarge",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

compliant_eks_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_eks_cluster.compliant",
		"type": "aws_eks_cluster",
		"values": {
			"name": "my-cluster",
			"vpc_config": [{
				"endpoint_public_access": false,
				"endpoint_private_access": true,
			}],
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_eks_public := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_eks_cluster.public",
		"type": "aws_eks_cluster",
		"values": {
			"name": "my-public-cluster",
			"vpc_config": [{
				"endpoint_public_access": true,
				"endpoint_private_access": false,
			}],
			"tags": {},
		},
	},
]}}}

compliant_budget_input := {
	"planned_values": {"root_module": {"resources": []}},
	"cost_estimate": {
		"monthly_cost": 3000,
		"resource_costs": [],
	},
	"metadata": {"team_tier": "growth"},
}

noncompliant_budget_exceeded := {
	"planned_values": {"root_module": {"resources": []}},
	"cost_estimate": {
		"monthly_cost": 8000,
		"resource_costs": [],
	},
	"metadata": {"team_tier": "growth"},
}

noncompliant_budget_no_tier := {
	"planned_values": {"root_module": {"resources": []}},
	"cost_estimate": {
		"monthly_cost": 15000,
		"resource_costs": [],
	},
	"metadata": {},
}

noncompliant_budget_resource := {
	"planned_values": {"root_module": {"resources": []}},
	"cost_estimate": {
		"monthly_cost": 2000,
		"resource_costs": [{"name": "big-rds", "monthly_cost": 7000}],
	},
	"metadata": {"team_tier": "growth"},
}

compliant_encryption_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_sqs_queue.compliant",
		"type": "aws_sqs_queue",
		"values": {
			"kms_master_key_id": "arn:aws:kms:us-east-1:123456789:key/abc",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_sns_topic.compliant",
		"type": "aws_sns_topic",
		"values": {
			"kms_master_key_id": "arn:aws:kms:us-east-1:123456789:key/def",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_cloudwatch_log_group.compliant",
		"type": "aws_cloudwatch_log_group",
		"values": {
			"kms_key_id": "arn:aws:kms:us-east-1:123456789:key/ghi",
			"retention_in_days": 365,
			"name": "/aws/lambda/my-func",
		},
	},
	{
		"address": "aws_efs_file_system.compliant",
		"type": "aws_efs_file_system",
		"values": {
			"encrypted": true,
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
	{
		"address": "aws_dynamodb_table.compliant",
		"type": "aws_dynamodb_table",
		"values": {
			"server_side_encryption": [{"enabled": true}],
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_encryption_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_sqs_queue.no_encryption",
		"type": "aws_sqs_queue",
		"values": {"tags": {}},
	},
	{
		"address": "aws_sns_topic.no_encryption",
		"type": "aws_sns_topic",
		"values": {"tags": {}},
	},
	{
		"address": "aws_cloudwatch_log_group.no_encryption",
		"type": "aws_cloudwatch_log_group",
		"values": {"name": "/test/logs"},
	},
	{
		"address": "aws_efs_file_system.no_encryption",
		"type": "aws_efs_file_system",
		"values": {
			"encrypted": false,
			"tags": {},
		},
	},
]}}}

compliant_tagging_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.tagged",
		"type": "aws_instance",
		"values": {
			"instance_type": "t3.micro",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_tagging_missing := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.untagged",
		"type": "aws_instance",
		"values": {
			"instance_type": "t3.micro",
			"tags": {"Environment": "production"},
		},
	},
]}}}

noncompliant_tagging_invalid_env := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_instance.bad_env",
		"type": "aws_instance",
		"values": {
			"instance_type": "t3.micro",
			"tags": {
				"Environment": "test-invalid",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

compliant_cloudtrail_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_cloudtrail.compliant",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_cloudtrail_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_cloudtrail.noncompliant",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": false,
			"is_multi_region_trail": false,
		},
	},
]}}}

noncompliant_soc2_sg_input := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_security_group_rule.open_ssh",
		"type": "aws_security_group_rule",
		"values": {
			"type": "ingress",
			"from_port": 22,
			"to_port": 22,
			"cidr_blocks": ["0.0.0.0/0"],
		},
	},
	{
		"address": "aws_cloudtrail.main",
		"type": "aws_cloudtrail",
		"values": {
			"enable_log_file_validation": true,
			"is_multi_region_trail": true,
			"cloud_watch_logs_group_arn": "arn:aws:logs:us-east-1:123456789:log-group:ct",
		},
	},
	{
		"address": "aws_guardduty_detector.main",
		"type": "aws_guardduty_detector",
		"values": {"enable": true},
	},
]}}}

noncompliant_logging_vpc := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_vpc.no_flow_logs",
		"type": "aws_vpc",
		"values": {
			"id": "vpc-123",
			"tags": {
				"Environment": "production",
				"Project": "terraforge",
				"Team": "platform",
				"CostCenter": "CC-1234",
				"Owner": "team-platform",
				"ManagedBy": "terraform",
			},
		},
	},
]}}}

noncompliant_logging_cw := {"planned_values": {"root_module": {"resources": [
	{
		"address": "aws_cloudwatch_log_group.short_retention",
		"type": "aws_cloudwatch_log_group",
		"values": {
			"name": "/app/logs",
			"retention_in_days": 30,
			"kms_key_id": "arn:aws:kms:us-east-1:123:key/abc",
		},
	},
]}}}

# ==========================================================================
# Security Policy Tests: No Public S3
# ==========================================================================

# Test: compliant S3 bucket with public access block should produce no deny.
test_s3_compliant_no_deny if {
	result := security.deny with input as compliant_s3_input
	count(result) == 0
}

# Test: S3 bucket without public access block should be denied.
test_s3_no_public_access_block_denied if {
	result := security.deny with input as noncompliant_s3_input
	count(result) > 0
	some msg in result
	contains(msg, "public access block")
}

# Test: S3 bucket with partial public access block should be denied.
test_s3_partial_public_access_block_denied if {
	result := security.deny with input as noncompliant_s3_partial_block
	count(result) > 0
	some msg in result
	contains(msg, "block_public_policy")
}

# ==========================================================================
# Security Policy Tests: Encryption Required
# ==========================================================================

# Test: compliant encrypted resources should produce no deny.
test_encryption_compliant_no_deny if {
	result := security.deny with input as compliant_encryption_input
	count(result) == 0
}

# Test: unencrypted resources should be denied.
test_encryption_sqs_denied if {
	result := security.deny with input as noncompliant_encryption_input
	count(result) > 0
	some msg in result
	contains(msg, "SQS queue")
}

test_encryption_sns_denied if {
	result := security.deny with input as noncompliant_encryption_input
	count(result) > 0
	some msg in result
	contains(msg, "SNS topic")
}

test_encryption_cloudwatch_denied if {
	result := security.deny with input as noncompliant_encryption_input
	count(result) > 0
	some msg in result
	contains(msg, "CloudWatch Log Group")
}

test_encryption_efs_denied if {
	result := security.deny with input as noncompliant_encryption_input
	count(result) > 0
	some msg in result
	contains(msg, "EFS file system")
}

# Test: compliant EBS with encryption should produce no deny.
test_ebs_compliant_no_deny if {
	result := security.deny with input as compliant_ebs_input
	count(result) == 0
}

# Test: unencrypted EBS should be denied.
test_ebs_unencrypted_denied if {
	result := security.deny with input as noncompliant_ebs_input
	count(result) > 0
	some msg in result
	contains(msg, "EBS volume")
}

# Test: compliant RDS with encryption should produce no deny for encryption.
test_rds_compliant_no_encryption_deny if {
	result := security.deny with input as compliant_rds_input
	not any_msg_contains(result, "storage_encrypted")
}

# Test: unencrypted RDS should be denied.
test_rds_unencrypted_denied if {
	result := security.deny with input as noncompliant_rds_input
	some msg in result
	contains(msg, "storage_encrypted")
}

# ==========================================================================
# Security Policy Tests: No Public Endpoints
# ==========================================================================

# Test: compliant EKS cluster with private endpoint should produce no deny.
test_eks_private_no_deny if {
	result := security.deny with input as compliant_eks_input
	count(result) == 0
}

# Test: EKS cluster with public endpoint should be denied.
test_eks_public_denied if {
	result := security.deny with input as noncompliant_eks_public
	count(result) > 0
	some msg in result
	contains(msg, "public API endpoint")
}

# Test: publicly accessible RDS should be denied.
test_rds_public_denied if {
	result := security.deny with input as noncompliant_rds_input
	some msg in result
	contains(msg, "publicly accessible")
}

# ==========================================================================
# Security Policy Tests: IAM Least Privilege
# ==========================================================================

# Test: compliant IAM policy with specific actions should produce no deny.
test_iam_compliant_no_deny if {
	result := security.deny with input as compliant_iam_input
	count(result) == 0
}

# Test: IAM policy with wildcard actions should be denied.
test_iam_wildcard_actions_denied if {
	result := security.deny with input as noncompliant_iam_wildcard_actions
	count(result) > 0
	some msg in result
	contains(msg, "wildcard (*) actions")
}

# Test: IAM policy with wildcard resources should be denied.
test_iam_wildcard_resources_denied if {
	result := security.deny with input as noncompliant_iam_wildcard_resources
	count(result) > 0
	some msg in result
	contains(msg, "wildcard (*) resources")
}

# ==========================================================================
# Cost Policy Tests: Budget Limits
# ==========================================================================

# Test: cost within budget should produce no deny.
test_budget_compliant_no_deny if {
	result := cost.deny with input as compliant_budget_input
	count(result) == 0
}

# Test: cost exceeding budget should be denied.
test_budget_exceeded_denied if {
	result := cost.deny with input as noncompliant_budget_exceeded
	count(result) > 0
	some msg in result
	contains(msg, "exceeds the budget limit")
}

# Test: cost exceeding default budget (no tier) should be denied.
test_budget_no_tier_exceeded_denied if {
	result := cost.deny with input as noncompliant_budget_no_tier
	count(result) > 0
	some msg in result
	contains(msg, "default budget limit")
}

# Test: single resource exceeding per-resource threshold should be denied.
test_budget_resource_exceeded_denied if {
	result := cost.deny with input as noncompliant_budget_resource
	count(result) > 0
	some msg in result
	contains(msg, "per-resource threshold")
}

# ==========================================================================
# Cost Policy Tests: Instance Type Allowlist
# ==========================================================================

# Test: approved instance type should produce no deny.
test_instance_type_compliant_no_deny if {
	result := cost.deny with input as compliant_ec2_input
	count(result) == 0
}

# Test: bare metal instance type should be denied.
test_instance_type_baremetal_denied if {
	result := cost.deny with input as noncompliant_ec2_baremetal
	count(result) > 0
	some msg in result
	contains(msg, "metal")
}

# Test: non-approved instance family should be denied.
test_instance_type_bad_family_denied if {
	result := cost.deny with input as noncompliant_ec2_bad_family
	count(result) > 0
	some msg in result
	contains(msg, "non-approved")
}

# ==========================================================================
# Compliance Policy Tests: Tagging Required
# ==========================================================================

# Test: properly tagged resource should produce no deny.
test_tagging_compliant_no_deny if {
	result := compliance.deny with input as compliant_tagging_input
	count(result) == 0
}

# Test: resource missing required tags should be denied.
test_tagging_missing_denied if {
	result := compliance.deny with input as noncompliant_tagging_missing
	count(result) > 0
	some msg in result
	contains(msg, "missing required tag")
}

# Test: resource with invalid Environment tag should be denied.
test_tagging_invalid_env_denied if {
	result := compliance.deny with input as noncompliant_tagging_invalid_env
	count(result) > 0
	some msg in result
	contains(msg, "invalid Environment tag")
}

# ==========================================================================
# Compliance Policy Tests: PCI-DSS
# ==========================================================================

# Test: PCI-compliant RDS should produce no PCI deny messages.
test_pci_rds_compliant if {
	result := compliance.deny with input as compliant_rds_input
	not any_msg_contains(result, "PCI-DSS")
}

# Test: non-compliant RDS should trigger PCI deny for encryption.
test_pci_rds_noncompliant_encryption if {
	result := compliance.deny with input as noncompliant_rds_input
	some msg in result
	contains(msg, "PCI-DSS Req 3")
}

# Test: non-compliant RDS should trigger PCI deny for public access.
test_pci_rds_noncompliant_public if {
	result := compliance.deny with input as noncompliant_rds_input
	some msg in result
	contains(msg, "PCI-DSS Req 7")
}

# ==========================================================================
# Compliance Policy Tests: SOC2
# ==========================================================================

# Test: compliant CloudTrail should produce no SOC2 CC7 deny.
test_soc2_cloudtrail_compliant if {
	result := compliance.deny with input as compliant_cloudtrail_input
	not any_msg_contains(result, "SOC2 CC7")
}

# Test: non-compliant CloudTrail should trigger SOC2 deny.
test_soc2_cloudtrail_noncompliant if {
	result := compliance.deny with input as noncompliant_cloudtrail_input
	some msg in result
	contains(msg, "SOC2 CC7")
}

# Test: open SSH security group rule should trigger SOC2 CC6 deny.
test_soc2_open_ssh_denied if {
	result := compliance.deny with input as noncompliant_soc2_sg_input
	some msg in result
	contains(msg, "SOC2 CC6")
	contains(msg, "port 22")
}

# ==========================================================================
# Compliance Policy Tests: Logging Required
# ==========================================================================

# Test: VPC without flow logs should be denied.
test_logging_vpc_no_flow_logs_denied if {
	result := compliance.deny with input as noncompliant_logging_vpc
	some msg in result
	contains(msg, "VPC Flow Logs")
}

# Test: CloudWatch Log Group with short retention should be denied.
test_logging_short_retention_denied if {
	result := compliance.deny with input as noncompliant_logging_cw
	some msg in result
	contains(msg, "minimum 90 days")
}

# ==========================================================================
# Helpers
# ==========================================================================

any_msg_contains(messages, substring) if {
	some msg in messages
	contains(msg, substring)
}
