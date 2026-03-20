# Policy: No Public Endpoints
#
# Denies publicly accessible endpoints for sensitive services.
# Covers RDS instances/clusters, ElastiCache clusters, and EKS API servers.
# Public-facing database and cache endpoints are a critical attack surface
# and must be kept within private subnets.

package terraforge.security

import rego.v1

# Deny RDS instances with public accessibility enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	resource.values.publicly_accessible == true

	msg := sprintf(
		"RDS instance '%s' must not be publicly accessible. "+
		"Set publicly_accessible to false.",
		[resource.address],
	)
}

# Deny RDS clusters with public accessibility enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_rds_cluster"
	resource.values.publicly_accessible == true

	msg := sprintf(
		"RDS cluster '%s' must not be publicly accessible. "+
		"Set publicly_accessible to false.",
		[resource.address],
	)
}

# Deny ElastiCache replication groups without transit encryption.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_elasticache_replication_group"
	resource.values.transit_encryption_enabled != true

	msg := sprintf(
		"ElastiCache replication group '%s' must have transit_encryption_enabled set to true.",
		[resource.address],
	)
}

# Deny ElastiCache clusters that are not in a subnet group (indicating potential public access).
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_elasticache_cluster"
	not resource.values.subnet_group_name

	msg := sprintf(
		"ElastiCache cluster '%s' must be deployed in a subnet group "+
		"to prevent public endpoint exposure. Set subnet_group_name.",
		[resource.address],
	)
}

# Deny EKS clusters with public API endpoint access enabled.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_eks_cluster"
	some vpc_config in resource.values.vpc_config
	vpc_config.endpoint_public_access == true

	msg := sprintf(
		"EKS cluster '%s' must not have a public API endpoint. "+
		"Set endpoint_public_access to false in vpc_config.",
		[resource.address],
	)
}

# Deny EKS clusters without private API endpoint access.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_eks_cluster"
	some vpc_config in resource.values.vpc_config
	vpc_config.endpoint_private_access != true

	msg := sprintf(
		"EKS cluster '%s' must have private API endpoint enabled. "+
		"Set endpoint_private_access to true in vpc_config.",
		[resource.address],
	)
}
