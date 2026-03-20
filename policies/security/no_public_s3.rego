# Policy: No Public S3 Buckets
#
# Ensures all S3 buckets have public access blocking enabled.
# S3 buckets exposed to the public internet pose significant data
# exfiltration risks. This policy requires that every S3 bucket
# has the aws_s3_bucket_public_access_block resource configured
# with all four blocking settings enabled.

package terraforge.security

import rego.v1

# Deny S3 buckets that lack a public access block configuration entirely.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket"
	bucket_name := resource.values.bucket

	not has_public_access_block(bucket_name)

	msg := sprintf(
		"S3 bucket '%s' does not have a public access block configuration. "+
		"All S3 buckets must have aws_s3_bucket_public_access_block configured.",
		[bucket_name],
	)
}

# Deny S3 public access blocks where block_public_acls is not enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_public_access_block"
	resource.values.block_public_acls != true

	msg := sprintf(
		"S3 public access block '%s' must have block_public_acls set to true.",
		[resource.address],
	)
}

# Deny S3 public access blocks where block_public_policy is not enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_public_access_block"
	resource.values.block_public_policy != true

	msg := sprintf(
		"S3 public access block '%s' must have block_public_policy set to true.",
		[resource.address],
	)
}

# Deny S3 public access blocks where ignore_public_acls is not enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_public_access_block"
	resource.values.ignore_public_acls != true

	msg := sprintf(
		"S3 public access block '%s' must have ignore_public_acls set to true.",
		[resource.address],
	)
}

# Deny S3 public access blocks where restrict_public_buckets is not enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_public_access_block"
	resource.values.restrict_public_buckets != true

	msg := sprintf(
		"S3 public access block '%s' must have restrict_public_buckets set to true.",
		[resource.address],
	)
}

# Helper: check if a bucket has an associated public access block resource.
has_public_access_block(bucket_name) if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_s3_bucket_public_access_block"
	resource.values.bucket == bucket_name
}
