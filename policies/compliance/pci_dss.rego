# Policy: PCI-DSS Compliance
#
# Enforces PCI-DSS requirements for cardholder data environments:
# - Requirement 3: Protect stored cardholder data (encryption at rest)
# - Requirement 4: Encrypt transmission of cardholder data (encryption in transit)
# - Requirement 10: Track and monitor all access (logging enabled)
# - Requirement 7: Restrict access to cardholder data (no public access to data stores)

package terraforge.compliance

import rego.v1

# ---------------------------------------------------------------------------
# PCI-DSS Requirement 3: Encryption at rest for data stores
# ---------------------------------------------------------------------------

# Deny RDS instances without encryption at rest.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	resource.values.storage_encrypted != true

	msg := sprintf(
		"PCI-DSS Req 3: RDS instance '%s' must have storage_encrypted enabled. "+
		"Cardholder data must be encrypted at rest.",
		[resource.address],
	)
}

# Deny DynamoDB tables without encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_dynamodb_table"
	not has_sse_enabled(resource)

	msg := sprintf(
		"PCI-DSS Req 3: DynamoDB table '%s' must have server-side encryption "+
		"enabled with a customer-managed key.",
		[resource.address],
	)
}

# Deny S3 buckets without encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket"
	not has_s3_encryption_config(resource.values.bucket)

	msg := sprintf(
		"PCI-DSS Req 3: S3 bucket '%s' must have server-side encryption configured.",
		[resource.values.bucket],
	)
}

# ---------------------------------------------------------------------------
# PCI-DSS Requirement 4: Encryption in transit
# ---------------------------------------------------------------------------

# Deny RDS instances without TLS enforcement (no parameter group enforcing SSL).
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	not resource.values.ca_cert_identifier

	msg := sprintf(
		"PCI-DSS Req 4: RDS instance '%s' should have ca_cert_identifier set "+
		"to enforce TLS for data in transit.",
		[resource.address],
	)
}

# Deny ElastiCache without transit encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_elasticache_replication_group"
	resource.values.transit_encryption_enabled != true

	msg := sprintf(
		"PCI-DSS Req 4: ElastiCache replication group '%s' must have "+
		"transit_encryption_enabled set to true.",
		[resource.address],
	)
}

# Deny ALB listeners not using HTTPS.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_lb_listener"
	resource.values.protocol == "HTTP"
	resource.values.port == 80
	not has_redirect_to_https(resource)

	msg := sprintf(
		"PCI-DSS Req 4: ALB listener '%s' uses HTTP. "+
		"Must use HTTPS or redirect to HTTPS for data in transit.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# PCI-DSS Requirement 10: Logging and monitoring
# ---------------------------------------------------------------------------

# Deny CloudTrail without log file validation.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudtrail"
	resource.values.enable_log_file_validation != true

	msg := sprintf(
		"PCI-DSS Req 10: CloudTrail '%s' must have enable_log_file_validation "+
		"set to true for audit log integrity.",
		[resource.address],
	)
}

# Deny CloudTrail without multi-region logging.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_cloudtrail"
	resource.values.is_multi_region_trail != true

	msg := sprintf(
		"PCI-DSS Req 10: CloudTrail '%s' must be a multi-region trail "+
		"to capture all API activity.",
		[resource.address],
	)
}

# ---------------------------------------------------------------------------
# PCI-DSS Requirement 7: No public access to data stores
# ---------------------------------------------------------------------------

# Deny publicly accessible RDS instances.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	resource.values.publicly_accessible == true

	msg := sprintf(
		"PCI-DSS Req 7: RDS instance '%s' must not be publicly accessible. "+
		"Cardholder data must not be exposed to the internet.",
		[resource.address],
	)
}

# Deny S3 buckets without public access blocking.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket"
	not has_s3_public_access_block(resource.values.bucket)

	msg := sprintf(
		"PCI-DSS Req 7: S3 bucket '%s' must have a public access block "+
		"configured to prevent unauthorized access.",
		[resource.values.bucket],
	)
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

has_sse_enabled(resource) if {
	some sse in resource.values.server_side_encryption
	sse.enabled == true
}

has_s3_encryption_config(bucket_name) if {
	some r in input.planned_values.root_module.resources
	r.type == "aws_s3_bucket_server_side_encryption_configuration"
	r.values.bucket == bucket_name
}

has_s3_public_access_block(bucket_name) if {
	some r in input.planned_values.root_module.resources
	r.type == "aws_s3_bucket_public_access_block"
	r.values.bucket == bucket_name
}

has_redirect_to_https(resource) if {
	some action in resource.values.default_action
	action.type == "redirect"
	action.redirect[_].protocol == "HTTPS"
}
