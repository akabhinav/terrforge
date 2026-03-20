"""
Cost Estimator for TerraForge.

Parses terraform plan JSON output, maps planned resources to estimated
monthly costs, compares against team budgets, and generates cost reports.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


@dataclass
class ResourceCost:
    """Estimated cost for a single resource."""

    address: str
    resource_type: str
    action: str  # "create", "update", "delete", "no-op"
    monthly_cost_usd: float
    hourly_cost_usd: float
    cost_components: list[dict[str, Any]] = field(default_factory=list)
    notes: str = ""


@dataclass
class CostReport:
    """Aggregated cost report for a terraform plan."""

    stack_name: str
    resources: list[ResourceCost] = field(default_factory=list)
    total_monthly_cost_usd: float = 0.0
    delta_monthly_cost_usd: float = 0.0
    budget_limit_usd: float | None = None
    budget_exceeded: bool = False
    budget_utilization_pct: float = 0.0
    warnings: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        """Serialize the cost report to a dictionary."""
        return {
            "stack_name": self.stack_name,
            "total_monthly_cost_usd": round(self.total_monthly_cost_usd, 2),
            "delta_monthly_cost_usd": round(self.delta_monthly_cost_usd, 2),
            "budget_limit_usd": self.budget_limit_usd,
            "budget_exceeded": self.budget_exceeded,
            "budget_utilization_pct": round(self.budget_utilization_pct, 1),
            "warnings": self.warnings,
            "resources": [
                {
                    "address": r.address,
                    "resource_type": r.resource_type,
                    "action": r.action,
                    "monthly_cost_usd": round(r.monthly_cost_usd, 2),
                    "cost_components": r.cost_components,
                    "notes": r.notes,
                }
                for r in self.resources
            ],
        }

    def to_markdown(self) -> str:
        """Render the cost report as a Markdown string."""
        lines = [
            f"### Cost Estimate: {self.stack_name}",
            "",
            f"| Metric | Value |",
            f"|--------|-------|",
            f"| Total Monthly Cost | ${self.total_monthly_cost_usd:,.2f} |",
            f"| Cost Delta | ${self.delta_monthly_cost_usd:+,.2f} |",
        ]

        if self.budget_limit_usd is not None:
            lines.append(
                f"| Budget | ${self.budget_limit_usd:,.2f} "
                f"({self.budget_utilization_pct:.0f}% utilized) |"
            )
            status = "EXCEEDED" if self.budget_exceeded else "OK"
            lines.append(f"| Budget Status | {status} |")

        lines.extend(["", "#### Resource Breakdown", ""])
        lines.append("| Resource | Type | Action | Monthly Cost |")
        lines.append("|----------|------|--------|-------------|")

        for r in sorted(self.resources, key=lambda x: x.monthly_cost_usd, reverse=True):
            if r.monthly_cost_usd > 0 or r.action in ("create", "delete"):
                lines.append(
                    f"| `{r.address}` | {r.resource_type} | {r.action} "
                    f"| ${r.monthly_cost_usd:,.2f} |"
                )

        if self.warnings:
            lines.extend(["", "#### Warnings", ""])
            for warning in self.warnings:
                lines.append(f"- {warning}")

        return "\n".join(lines)


# Estimated monthly costs per resource type.
# These are rough estimates for us-east-1; a production system would
# integrate with the AWS Price List API or Infracost.
_COST_TABLE: dict[str, dict[str, Any]] = {
    "aws_instance": {
        "base_monthly": 0,
        "hourly_by_type": {
            "t3.micro": 0.0104,
            "t3.small": 0.0208,
            "t3.medium": 0.0416,
            "t3.large": 0.0832,
            "t3.xlarge": 0.1664,
            "m5.large": 0.096,
            "m5.xlarge": 0.192,
            "m5.2xlarge": 0.384,
            "r6g.large": 0.1008,
            "r6g.xlarge": 0.2016,
            "c5.large": 0.085,
            "c5.xlarge": 0.17,
        },
        "default_hourly": 0.10,
    },
    "aws_db_instance": {
        "base_monthly": 0,
        "hourly_by_type": {
            "db.t4g.micro": 0.016,
            "db.t4g.small": 0.032,
            "db.t4g.medium": 0.065,
            "db.r6g.large": 0.26,
            "db.r6g.xlarge": 0.52,
            "db.r6g.2xlarge": 1.04,
        },
        "default_hourly": 0.20,
        "storage_per_gb_monthly": 0.115,
    },
    "aws_rds_cluster": {
        "base_monthly": 0,
        "hourly_by_type": {
            "db.r6g.large": 0.26,
            "db.r6g.xlarge": 0.52,
            "db.serverless": 0.06,  # per ACU-hour
        },
        "default_hourly": 0.30,
        "storage_per_gb_monthly": 0.10,
    },
    "aws_ecs_service": {
        "description": "Fargate pricing based on vCPU and memory",
        "per_vcpu_hour": 0.04048,
        "per_gb_memory_hour": 0.004445,
        "default_monthly": 30.0,
    },
    "aws_lambda_function": {
        "description": "Pay per invocation and duration",
        "base_monthly": 0,
        "default_monthly": 5.0,
    },
    "aws_s3_bucket": {
        "base_monthly": 0,
        "per_gb_monthly": 0.023,
        "default_monthly": 2.30,
    },
    "aws_cloudfront_distribution": {
        "base_monthly": 0,
        "per_10k_requests": 0.01,
        "per_gb_transfer": 0.085,
        "default_monthly": 10.0,
    },
    "aws_nat_gateway": {
        "hourly": 0.045,
        "per_gb_processed": 0.045,
        "base_monthly": 32.40,
    },
    "aws_lb": {
        "hourly": 0.0225,
        "base_monthly": 16.20,
    },
    "aws_dynamodb_table": {
        "base_monthly": 0,
        "per_wcu_monthly": 0.47,
        "per_rcu_monthly": 0.09,
        "default_monthly": 1.0,  # On-demand has no base cost
    },
    "aws_sqs_queue": {
        "base_monthly": 0,
        "per_million_requests": 0.40,
        "default_monthly": 0.0,
    },
    "aws_sns_topic": {
        "base_monthly": 0,
        "default_monthly": 0.0,
    },
    "aws_kms_key": {
        "base_monthly": 1.0,
    },
    "aws_secretsmanager_secret": {
        "base_monthly": 0.40,
    },
    "aws_cloudwatch_dashboard": {
        "base_monthly": 3.0,
    },
    "aws_cloudwatch_log_group": {
        "per_gb_ingested": 0.50,
        "default_monthly": 5.0,
    },
    "aws_cloudwatch_metric_alarm": {
        "base_monthly": 0.10,
    },
    "aws_route53_zone": {
        "base_monthly": 0.50,
    },
    "aws_waf_web_acl": {
        "base_monthly": 5.0,
        "per_rule_monthly": 1.0,
    },
    "aws_backup_vault": {
        "per_gb_monthly": 0.05,
        "default_monthly": 0.0,
    },
    "aws_codedeploy_app": {
        "base_monthly": 0.0,
    },
}


class CostEstimator:
    """
    Estimates infrastructure costs from terraform plan JSON output.

    Parses planned resource changes, maps each to an estimated monthly cost
    using a built-in cost table, and generates a report with budget comparison.
    """

    def __init__(self, budget_usd: float | None = None) -> None:
        """
        Args:
            budget_usd: Optional monthly budget limit in USD. If set, the
                report will flag when estimated costs exceed this amount.
        """
        self._budget_usd = budget_usd
        self._cost_table = dict(_COST_TABLE)

    def estimate_from_plan_file(
        self, plan_path: str | Path, stack_name: str = "default"
    ) -> CostReport:
        """
        Estimate costs from a terraform plan JSON file.

        Args:
            plan_path: Path to the terraform plan JSON file
                (produced by `terraform show -json plan.out`).
            stack_name: Name for the report.

        Returns:
            A CostReport with per-resource and aggregate cost estimates.
        """
        plan_path = Path(plan_path)
        with plan_path.open() as f:
            plan_data = json.load(f)
        return self.estimate_from_plan(plan_data, stack_name)

    def estimate_from_plan(
        self, plan_data: dict[str, Any], stack_name: str = "default"
    ) -> CostReport:
        """
        Estimate costs from parsed terraform plan JSON data.

        Args:
            plan_data: Parsed terraform plan JSON.
            stack_name: Name for the report.

        Returns:
            A CostReport with per-resource and aggregate cost estimates.
        """
        report = CostReport(stack_name=stack_name, budget_limit_usd=self._budget_usd)

        resource_changes = plan_data.get("resource_changes", [])

        for change in resource_changes:
            actions = change.get("change", {}).get("actions", [])

            # Determine action
            if actions == ["no-op"] or actions == ["read"]:
                action = "no-op"
            elif "delete" in actions and "create" in actions:
                action = "replace"
            elif "create" in actions:
                action = "create"
            elif "delete" in actions:
                action = "delete"
            elif "update" in actions:
                action = "update"
            else:
                continue

            resource_cost = self._estimate_resource(change, action)
            report.resources.append(resource_cost)

        # Compute totals
        report.total_monthly_cost_usd = sum(
            r.monthly_cost_usd for r in report.resources if r.action != "delete"
        )

        # Delta: cost of new/changed resources minus deleted ones
        for r in report.resources:
            if r.action in ("create", "replace"):
                report.delta_monthly_cost_usd += r.monthly_cost_usd
            elif r.action == "delete":
                report.delta_monthly_cost_usd -= r.monthly_cost_usd

        # Budget check
        if self._budget_usd is not None and self._budget_usd > 0:
            report.budget_utilization_pct = (
                report.total_monthly_cost_usd / self._budget_usd
            ) * 100
            report.budget_exceeded = report.total_monthly_cost_usd > self._budget_usd

            if report.budget_exceeded:
                overage = report.total_monthly_cost_usd - self._budget_usd
                report.warnings.append(
                    f"Budget exceeded by ${overage:,.2f}/month "
                    f"(${report.total_monthly_cost_usd:,.2f} vs "
                    f"${self._budget_usd:,.2f} budget)"
                )
            elif report.budget_utilization_pct > 80:
                report.warnings.append(
                    f"Budget utilization at {report.budget_utilization_pct:.0f}% "
                    f"- approaching limit"
                )

        # Warn about expensive resources
        for r in report.resources:
            if r.monthly_cost_usd > 500 and r.action == "create":
                report.warnings.append(
                    f"High-cost resource: {r.address} "
                    f"(${r.monthly_cost_usd:,.2f}/month)"
                )

        return report

    def set_budget(self, budget_usd: float) -> None:
        """Update the budget limit."""
        self._budget_usd = budget_usd

    def register_cost(self, resource_type: str, cost_config: dict[str, Any]) -> None:
        """Register or override cost data for a resource type."""
        self._cost_table[resource_type] = cost_config

    def _estimate_resource(
        self, change: dict[str, Any], action: str
    ) -> ResourceCost:
        """Estimate the monthly cost of a single resource change."""
        address = change.get("address", "unknown")
        resource_type = change.get("type", "unknown")
        after = change.get("change", {}).get("after", {}) or {}

        cost_info = self._cost_table.get(resource_type)

        if cost_info is None:
            return ResourceCost(
                address=address,
                resource_type=resource_type,
                action=action,
                monthly_cost_usd=0.0,
                hourly_cost_usd=0.0,
                notes="No cost data available for this resource type",
            )

        monthly_cost = 0.0
        hourly_cost = 0.0
        components: list[dict[str, Any]] = []

        # Base monthly cost
        if "base_monthly" in cost_info:
            monthly_cost += cost_info["base_monthly"]
            if cost_info["base_monthly"] > 0:
                components.append({
                    "name": "base",
                    "monthly_cost": cost_info["base_monthly"],
                })

        # Hourly pricing by instance type
        if "hourly_by_type" in cost_info:
            instance_type = after.get("instance_class") or after.get("instance_type", "")
            # Strip provider prefix if present (e.g., "db." prefix)
            hourly_rate = cost_info["hourly_by_type"].get(
                instance_type, cost_info.get("default_hourly", 0.10)
            )
            hourly_cost = hourly_rate
            monthly_cost += hourly_rate * 730  # Average hours/month
            components.append({
                "name": "compute",
                "instance_type": instance_type,
                "hourly_cost": hourly_rate,
                "monthly_cost": round(hourly_rate * 730, 2),
            })

        # Storage costs
        if "storage_per_gb_monthly" in cost_info:
            storage_gb = after.get("allocated_storage") or after.get("storage_gb", 0)
            if storage_gb:
                storage_cost = storage_gb * cost_info["storage_per_gb_monthly"]
                monthly_cost += storage_cost
                components.append({
                    "name": "storage",
                    "gb": storage_gb,
                    "monthly_cost": round(storage_cost, 2),
                })

        # Fixed hourly
        if "hourly" in cost_info and "hourly_by_type" not in cost_info:
            hourly_cost = cost_info["hourly"]
            monthly_cost += hourly_cost * 730
            components.append({
                "name": "compute",
                "hourly_cost": hourly_cost,
                "monthly_cost": round(hourly_cost * 730, 2),
            })

        # ECS Fargate specific
        if "per_vcpu_hour" in cost_info:
            vcpu = after.get("cpu", 256) / 1024  # Convert from CPU units
            memory_gb = after.get("memory", 512) / 1024  # Convert from MiB
            count = after.get("desired_count", 1)

            cpu_cost = vcpu * cost_info["per_vcpu_hour"] * 730 * count
            mem_cost = memory_gb * cost_info["per_gb_memory_hour"] * 730 * count
            monthly_cost += cpu_cost + mem_cost
            hourly_cost = (
                vcpu * cost_info["per_vcpu_hour"]
                + memory_gb * cost_info["per_gb_memory_hour"]
            ) * count
            components.extend([
                {"name": "fargate_cpu", "vcpu": vcpu, "monthly_cost": round(cpu_cost, 2)},
                {"name": "fargate_memory", "gb": memory_gb, "monthly_cost": round(mem_cost, 2)},
            ])

        # Default monthly if nothing else matched
        if monthly_cost == 0.0 and "default_monthly" in cost_info:
            monthly_cost = cost_info["default_monthly"]
            components.append({
                "name": "estimated_default",
                "monthly_cost": cost_info["default_monthly"],
            })

        return ResourceCost(
            address=address,
            resource_type=resource_type,
            action=action,
            monthly_cost_usd=monthly_cost,
            hourly_cost_usd=hourly_cost,
            cost_components=components,
        )
