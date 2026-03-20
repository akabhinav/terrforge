# Policy: Budget Limits
#
# Denies deployments where the estimated monthly cost exceeds the
# team's allocated budget. Cost estimates are expected as part of the
# input under input.cost_estimate. Team budgets are defined in the
# policy data or input metadata.

package terraforge.cost

import rego.v1

# Default budget thresholds per team tier (USD/month).
default max_budget_usd := 10000

# Budget limits by team tier.
budget_by_tier := {
	"starter": 1000,
	"growth": 5000,
	"enterprise": 25000,
	"platform": 50000,
}

# Deny if estimated monthly cost exceeds the team budget.
deny contains msg if {
	estimated_cost := input.cost_estimate.monthly_cost
	team_tier := input.metadata.team_tier
	budget := budget_by_tier[team_tier]
	estimated_cost > budget

	msg := sprintf(
		"Estimated monthly cost ($%.2f) exceeds the budget limit ($%.2f) "+
		"for team tier '%s'. Request a budget increase or reduce resource usage.",
		[estimated_cost, budget, team_tier],
	)
}

# Deny if estimated monthly cost exceeds the default budget when no team tier is set.
deny contains msg if {
	estimated_cost := input.cost_estimate.monthly_cost
	not input.metadata.team_tier
	estimated_cost > max_budget_usd

	msg := sprintf(
		"Estimated monthly cost ($%.2f) exceeds the default budget limit ($%.2f). "+
		"Set a team_tier in metadata or reduce resource usage.",
		[estimated_cost, max_budget_usd],
	)
}

# Deny if any single resource exceeds the per-resource cost threshold.
deny contains msg if {
	some resource_cost in input.cost_estimate.resource_costs
	resource_cost.monthly_cost > 5000
	not resource_cost.approved

	msg := sprintf(
		"Resource '%s' has an estimated monthly cost of $%.2f which exceeds "+
		"the per-resource threshold of $5000. Obtain approval or use a smaller resource.",
		[resource_cost.name, resource_cost.monthly_cost],
	)
}

# Warn if cost is approaching the budget (over 80%).
warn contains msg if {
	estimated_cost := input.cost_estimate.monthly_cost
	team_tier := input.metadata.team_tier
	budget := budget_by_tier[team_tier]
	estimated_cost > budget * 0.8
	estimated_cost <= budget

	msg := sprintf(
		"Estimated monthly cost ($%.2f) is over 80%% of the budget ($%.2f) "+
		"for team tier '%s'. Consider optimizing resources.",
		[estimated_cost, budget, team_tier],
	)
}
