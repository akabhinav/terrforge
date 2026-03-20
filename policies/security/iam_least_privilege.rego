# Policy: IAM Least Privilege
#
# Enforces the principle of least privilege for IAM policies.
# Denies IAM policies that use wildcard (*) actions or wildcard (*)
# resources, which grant overly broad permissions and violate
# security best practices.

package terraforge.security

import rego.v1

# Deny IAM policies with wildcard actions.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	action_is_wildcard(statement.Action)

	msg := sprintf(
		"IAM policy '%s' uses wildcard (*) actions. "+
		"Follow the principle of least privilege and specify exact actions.",
		[resource.address],
	)
}

# Deny IAM policies with wildcard resources.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	resource_is_wildcard(statement.Resource)

	msg := sprintf(
		"IAM policy '%s' uses wildcard (*) resources. "+
		"Follow the principle of least privilege and specify exact resource ARNs.",
		[resource.address],
	)
}

# Deny IAM role inline policies with wildcard actions.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_role_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	action_is_wildcard(statement.Action)

	msg := sprintf(
		"IAM role policy '%s' uses wildcard (*) actions. "+
		"Follow the principle of least privilege and specify exact actions.",
		[resource.address],
	)
}

# Deny IAM role inline policies with wildcard resources.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_role_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	resource_is_wildcard(statement.Resource)

	msg := sprintf(
		"IAM role policy '%s' uses wildcard (*) resources. "+
		"Follow the principle of least privilege and specify exact resource ARNs.",
		[resource.address],
	)
}

# Deny IAM user inline policies with wildcard actions.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_user_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	action_is_wildcard(statement.Action)

	msg := sprintf(
		"IAM user policy '%s' uses wildcard (*) actions. "+
		"Follow the principle of least privilege and specify exact actions.",
		[resource.address],
	)
}

# Deny IAM group inline policies with wildcard actions.
deny contains msg if {
	some resource in input.planned_values.root_module.resources
	resource.type == "aws_iam_group_policy"
	policy_doc := json.unmarshal(resource.values.policy)
	some statement in policy_doc.Statement
	statement.Effect == "Allow"
	action_is_wildcard(statement.Action)

	msg := sprintf(
		"IAM group policy '%s' uses wildcard (*) actions. "+
		"Follow the principle of least privilege and specify exact actions.",
		[resource.address],
	)
}

# Helper: check if an action is or contains a wildcard.
action_is_wildcard(action) if {
	action == "*"
}

action_is_wildcard(actions) if {
	is_array(actions)
	some a in actions
	a == "*"
}

# Helper: check if a resource is or contains a wildcard.
resource_is_wildcard(res) if {
	res == "*"
}

resource_is_wildcard(resources) if {
	is_array(resources)
	some r in resources
	r == "*"
}
