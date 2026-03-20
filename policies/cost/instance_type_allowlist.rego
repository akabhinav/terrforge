# Policy: Instance Type Allowlist
#
# Only allows approved instance types for EC2, RDS, and ElastiCache.
# Bare metal instances and very large instance types require explicit
# approval. This prevents accidental cost overruns from oversized instances.

package terraforge.cost

import rego.v1

# Approved EC2 instance type families (general purpose and common workloads).
approved_ec2_families := {
	"t3", "t3a", "t4g",
	"m5", "m5a", "m5d", "m6i", "m6g", "m7i", "m7g",
	"c5", "c5a", "c5d", "c6i", "c6g", "c7i", "c7g",
	"r5", "r5a", "r5d", "r6i", "r6g", "r7i", "r7g",
}

# Approved RDS instance type families.
approved_rds_families := {
	"db.t3", "db.t4g",
	"db.m5", "db.m6i", "db.m6g", "db.m7g",
	"db.r5", "db.r6i", "db.r6g", "db.r7g",
}

# Approved ElastiCache node type families.
approved_cache_families := {
	"cache.t3", "cache.t4g",
	"cache.m5", "cache.m6g", "cache.m7g",
	"cache.r5", "cache.r6g", "cache.r7g",
}

# Denied size suffixes (very large instances requiring approval).
denied_sizes := {"metal", "24xlarge", "32xlarge", "48xlarge", "56xlarge", "112xlarge"}

# Deny EC2 instances with non-approved instance type families.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_instance"
	instance_type := resource.values.instance_type
	family := extract_family(instance_type)
	not family in approved_ec2_families

	msg := sprintf(
		"EC2 instance '%s' uses non-approved instance type '%s'. "+
		"Approved families: %v.",
		[resource.address, instance_type, approved_ec2_families],
	)
}

# Deny EC2 instances with bare metal or very large sizes.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_instance"
	instance_type := resource.values.instance_type
	size := extract_size(instance_type)
	size in denied_sizes
	not instance_approved(resource)

	msg := sprintf(
		"EC2 instance '%s' uses size '%s' in instance type '%s' which requires "+
		"explicit approval. Add an 'approved' tag or use a smaller instance.",
		[resource.address, size, instance_type],
	)
}

# Deny RDS instances with non-approved instance class families.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	instance_class := resource.values.instance_class
	family := extract_rds_family(instance_class)
	not family in approved_rds_families

	msg := sprintf(
		"RDS instance '%s' uses non-approved instance class '%s'. "+
		"Approved families: %v.",
		[resource.address, instance_class, approved_rds_families],
	)
}

# Deny RDS instances with very large sizes.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_db_instance"
	instance_class := resource.values.instance_class
	size := extract_size(instance_class)
	size in denied_sizes
	not instance_approved(resource)

	msg := sprintf(
		"RDS instance '%s' uses size '%s' which requires explicit approval.",
		[resource.address, size],
	)
}

# Deny ElastiCache clusters with non-approved node type families.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_elasticache_cluster"
	node_type := resource.values.node_type
	family := extract_cache_family(node_type)
	not family in approved_cache_families

	msg := sprintf(
		"ElastiCache cluster '%s' uses non-approved node type '%s'. "+
		"Approved families: %v.",
		[resource.address, node_type, approved_cache_families],
	)
}

# Helper: extract instance family from type string like "m5.xlarge" -> "m5".
extract_family(instance_type) := family if {
	parts := split(instance_type, ".")
	family := parts[0]
}

# Helper: extract size from instance type string like "m5.xlarge" -> "xlarge".
extract_size(instance_type) := size if {
	parts := split(instance_type, ".")
	size := parts[count(parts) - 1]
}

# Helper: extract RDS family from class string like "db.m5.large" -> "db.m5".
extract_rds_family(instance_class) := family if {
	parts := split(instance_class, ".")
	count(parts) >= 3
	family := concat(".", [parts[0], parts[1]])
}

# Helper: extract cache family from node type like "cache.m5.large" -> "cache.m5".
extract_cache_family(node_type) := family if {
	parts := split(node_type, ".")
	count(parts) >= 3
	family := concat(".", [parts[0], parts[1]])
}

# Helper: check if an instance has been explicitly approved via tags.
instance_approved(resource) if {
	resource.values.tags.approved == "true"
}
