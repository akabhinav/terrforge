# Policy: Tagging Required
#
# Requires standard tags on all taggable resources. Proper tagging enables
# cost allocation, ownership tracking, environment identification, and
# automated management. Required tags: Environment, Project, Team,
# CostCenter, Owner, ManagedBy.

package terraforge.compliance

import rego.v1

# The set of required tags for all taggable resources.
required_tags := {"Environment", "Project", "Team", "CostCenter", "Owner", "ManagedBy"}

# Valid values for the Environment tag.
valid_environments := {"dev", "staging", "production", "sandbox", "shared"}

# Valid values for the ManagedBy tag.
valid_managed_by := {"terraform", "terraforge", "pulumi", "cloudformation"}

# Resource types that support tags.
taggable_resource_types := {
	"aws_instance",
	"aws_s3_bucket",
	"aws_db_instance",
	"aws_rds_cluster",
	"aws_ebs_volume",
	"aws_efs_file_system",
	"aws_dynamodb_table",
	"aws_sqs_queue",
	"aws_sns_topic",
	"aws_lambda_function",
	"aws_eks_cluster",
	"aws_elasticache_cluster",
	"aws_elasticache_replication_group",
	"aws_lb",
	"aws_lb_target_group",
	"aws_security_group",
	"aws_vpc",
	"aws_subnet",
	"aws_iam_role",
	"aws_cloudwatch_log_group",
	"aws_kinesis_stream",
	"aws_kms_key",
	"aws_secretsmanager_secret",
	"aws_ecr_repository",
	"aws_ecs_cluster",
	"aws_ecs_service",
	"aws_autoscaling_group",
	"aws_elasticsearch_domain",
	"aws_opensearch_domain",
	"aws_redshift_cluster",
}

# Deny taggable resources missing any required tag.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type in taggable_resource_types
	some tag_name in required_tags
	not has_tag(resource, tag_name)

	msg := sprintf(
		"Resource '%s' (type: %s) is missing required tag '%s'. "+
		"All taggable resources must have tags: %v.",
		[resource.address, resource.type, tag_name, required_tags],
	)
}

# Deny taggable resources with empty required tag values.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type in taggable_resource_types
	some tag_name in required_tags
	has_tag(resource, tag_name)
	resource.values.tags[tag_name] == ""

	msg := sprintf(
		"Resource '%s' has an empty value for required tag '%s'. "+
		"All required tags must have non-empty values.",
		[resource.address, tag_name],
	)
}

# Deny resources with invalid Environment tag values.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type in taggable_resource_types
	env_value := resource.values.tags.Environment
	env_value != ""
	not lower(env_value) in valid_environments

	msg := sprintf(
		"Resource '%s' has invalid Environment tag value '%s'. "+
		"Valid values are: %v.",
		[resource.address, env_value, valid_environments],
	)
}

# Deny resources with invalid ManagedBy tag values.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type in taggable_resource_types
	managed_value := resource.values.tags.ManagedBy
	managed_value != ""
	not lower(managed_value) in valid_managed_by

	msg := sprintf(
		"Resource '%s' has invalid ManagedBy tag value '%s'. "+
		"Valid values are: %v.",
		[resource.address, managed_value, valid_managed_by],
	)
}

# Helper: check if a resource has a specific tag.
has_tag(resource, tag_name) if {
	_ = resource.values.tags[tag_name]
}
