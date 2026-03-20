"""
Drift Detector for TerraForge.

Runs terraform plan in refresh-only mode to detect configuration drift,
parses the output to identify drifted resources, classifies drift severity,
and generates remediation recommendations.
"""

from __future__ import annotations

import json
import subprocess
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


class DriftSeverity(Enum):
    """Classification of drift severity."""

    INFO = "info"
    LOW = "low"
    MEDIUM = "medium"
    HIGH = "high"
    CRITICAL = "critical"


@dataclass
class DriftedResource:
    """A single resource that has drifted from its declared state."""

    address: str
    resource_type: str
    change_type: str  # "update", "delete", "create"
    changed_attributes: list[dict[str, Any]] = field(default_factory=list)
    severity: DriftSeverity = DriftSeverity.LOW
    remediation: str = ""


@dataclass
class DriftReport:
    """Summary report of all detected drift."""

    stack_name: str
    drift_count: int = 0
    drifted_resources: list[DriftedResource] = field(default_factory=list)
    has_critical_drift: bool = False
    raw_plan_output: str = ""
    error: str | None = None

    def to_dict(self) -> dict[str, Any]:
        """Serialize the report to a dictionary."""
        return {
            "stack_name": self.stack_name,
            "drift_count": self.drift_count,
            "has_critical_drift": self.has_critical_drift,
            "error": self.error,
            "drifted_resources": [
                {
                    "resource": r.address,
                    "resource_type": r.resource_type,
                    "change_type": r.change_type,
                    "severity": r.severity.value,
                    "changed_attributes": r.changed_attributes,
                    "change_summary": self._summarize_changes(r),
                    "remediation": r.remediation,
                }
                for r in self.drifted_resources
            ],
        }

    @staticmethod
    def _summarize_changes(resource: DriftedResource) -> str:
        """Create a human-readable summary of changes for a resource."""
        if resource.change_type == "delete":
            return f"{resource.address} exists in state but was deleted externally"
        if resource.change_type == "create":
            return f"{resource.address} was removed from config but still exists"

        attr_names = [a.get("attribute", "unknown") for a in resource.changed_attributes]
        if attr_names:
            return f"{resource.address}: {', '.join(attr_names[:5])} changed"
        return f"{resource.address} has drifted"


# Mapping of resource types and attribute patterns to severity levels
_SEVERITY_RULES: list[tuple[str | None, str | None, DriftSeverity]] = [
    # Critical: security-related resources
    ("aws_security_group", None, DriftSeverity.HIGH),
    ("aws_security_group_rule", None, DriftSeverity.HIGH),
    ("aws_iam_role", None, DriftSeverity.CRITICAL),
    ("aws_iam_policy", None, DriftSeverity.CRITICAL),
    ("aws_iam_role_policy_attachment", None, DriftSeverity.CRITICAL),
    ("aws_kms_key", None, DriftSeverity.HIGH),
    ("aws_s3_bucket_policy", None, DriftSeverity.HIGH),
    # High: networking
    ("aws_vpc", None, DriftSeverity.HIGH),
    ("aws_subnet", None, DriftSeverity.MEDIUM),
    ("aws_route_table", None, DriftSeverity.MEDIUM),
    ("aws_nat_gateway", None, DriftSeverity.MEDIUM),
    # Medium: compute and database
    ("aws_ecs_service", None, DriftSeverity.MEDIUM),
    ("aws_rds_cluster", None, DriftSeverity.MEDIUM),
    ("aws_db_instance", None, DriftSeverity.MEDIUM),
    ("aws_lambda_function", None, DriftSeverity.MEDIUM),
    # Attribute-based rules (any resource type)
    (None, "tags", DriftSeverity.INFO),
    (None, "description", DriftSeverity.INFO),
]

# Remediation templates keyed by resource type
_REMEDIATION_TEMPLATES: dict[str, str] = {
    "aws_security_group": (
        "Security group was modified outside Terraform. Review the changes "
        "for unauthorized access. Run `terrforge apply` to restore declared state, "
        "or update the configuration to match the desired state."
    ),
    "aws_iam_role": (
        "IAM role has drifted. This may indicate unauthorized privilege escalation. "
        "Audit CloudTrail logs for the change source. Run `terrforge apply` to restore."
    ),
    "aws_iam_policy": (
        "IAM policy has drifted. Review the policy document changes carefully. "
        "Run `terrforge apply` to restore, or update configuration if intentional."
    ),
    "aws_ecs_service": (
        "ECS service configuration has changed. This may have been caused by "
        "auto-scaling or a manual deployment. Check desired_count and task_definition."
    ),
    "aws_rds_cluster": (
        "RDS cluster has drifted. Check for parameter group changes or maintenance "
        "window updates. Run `terrforge apply` to reconcile."
    ),
    "aws_lambda_function": (
        "Lambda function configuration has changed. This may indicate a console "
        "deployment. Run `terrforge apply` to restore declared state."
    ),
}

_DEFAULT_REMEDIATION = (
    "Resource has drifted from declared state. Run `terrforge apply` to reconcile, "
    "or update the TerraForge configuration to match the current state if the "
    "change was intentional."
)


class DriftDetector:
    """
    Detects infrastructure drift by running terraform plan in refresh-only mode
    and analyzing the output.
    """

    def __init__(self, terraform_binary: str = "terraform") -> None:
        self._terraform = terraform_binary

    def detect(self, stack_name: str, stack_dir: str | Path) -> DriftReport:
        """
        Run drift detection for a single stack.

        Args:
            stack_name: Human-readable stack name for the report.
            stack_dir: Path to the stack's Terraform working directory.

        Returns:
            A DriftReport with all detected drift.
        """
        stack_dir = Path(stack_dir)
        report = DriftReport(stack_name=stack_name)

        # Run terraform plan -refresh-only and capture JSON output
        plan_json, error = self._run_refresh_plan(stack_dir)
        if error:
            report.error = error
            return report

        report.raw_plan_output = json.dumps(plan_json, indent=2)

        # Parse resource changes from plan
        resource_changes = plan_json.get("resource_changes", [])
        for change in resource_changes:
            actions = change.get("change", {}).get("actions", [])

            # Skip no-op resources
            if actions == ["no-op"] or actions == ["read"]:
                continue

            drifted = self._parse_resource_change(change)
            if drifted:
                report.drifted_resources.append(drifted)

        report.drift_count = len(report.drifted_resources)
        report.has_critical_drift = any(
            r.severity in (DriftSeverity.CRITICAL, DriftSeverity.HIGH)
            for r in report.drifted_resources
        )

        return report

    def detect_all(
        self, stacks: dict[str, str | Path]
    ) -> dict[str, DriftReport]:
        """
        Run drift detection across multiple stacks.

        Args:
            stacks: Mapping of stack_name -> stack_directory.

        Returns:
            Mapping of stack_name -> DriftReport.
        """
        reports: dict[str, DriftReport] = {}
        for stack_name, stack_dir in stacks.items():
            reports[stack_name] = self.detect(stack_name, stack_dir)
        return reports

    def _run_refresh_plan(
        self, stack_dir: Path
    ) -> tuple[dict[str, Any], str | None]:
        """
        Execute terraform plan -refresh-only and return parsed JSON output.

        Returns:
            Tuple of (plan_json_dict, error_message_or_none).
        """
        plan_file = stack_dir / ".terrforge-refresh-plan"

        # Generate the plan
        plan_cmd = [
            self._terraform, "plan",
            "-refresh-only",
            "-no-color",
            f"-out={plan_file}",
        ]

        try:
            result = subprocess.run(
                plan_cmd,
                cwd=str(stack_dir),
                capture_output=True,
                text=True,
                timeout=600,
            )
        except subprocess.TimeoutExpired:
            return {}, "terraform plan -refresh-only timed out"
        except FileNotFoundError:
            return {}, f"terraform binary not found: {self._terraform}"

        if result.returncode != 0:
            return {}, f"terraform plan failed:\n{result.stderr}"

        # Convert plan to JSON
        show_cmd = [
            self._terraform, "show",
            "-json",
            "-no-color",
            str(plan_file),
        ]

        try:
            result = subprocess.run(
                show_cmd,
                cwd=str(stack_dir),
                capture_output=True,
                text=True,
                timeout=120,
            )
        except subprocess.TimeoutExpired:
            return {}, "terraform show timed out"

        if result.returncode != 0:
            return {}, f"terraform show failed:\n{result.stderr}"

        try:
            plan_json = json.loads(result.stdout)
        except json.JSONDecodeError as exc:
            return {}, f"Failed to parse plan JSON: {exc}"

        # Clean up plan file
        try:
            plan_file.unlink(missing_ok=True)
        except OSError:
            pass

        return plan_json, None

    def _parse_resource_change(self, change: dict[str, Any]) -> DriftedResource | None:
        """Parse a single resource_change entry from terraform plan JSON."""
        address = change.get("address", "unknown")
        resource_type = change.get("type", "unknown")
        actions = change.get("change", {}).get("actions", [])

        if "delete" in actions and "create" in actions:
            change_type = "replace"
        elif "delete" in actions:
            change_type = "delete"
        elif "create" in actions:
            change_type = "create"
        elif "update" in actions:
            change_type = "update"
        else:
            return None

        # Extract changed attributes
        before = change.get("change", {}).get("before", {}) or {}
        after = change.get("change", {}).get("after", {}) or {}
        changed_attributes = self._diff_attributes(before, after)

        # Classify severity
        severity = self._classify_severity(resource_type, changed_attributes)

        # Generate remediation recommendation
        remediation = _REMEDIATION_TEMPLATES.get(resource_type, _DEFAULT_REMEDIATION)

        return DriftedResource(
            address=address,
            resource_type=resource_type,
            change_type=change_type,
            changed_attributes=changed_attributes,
            severity=severity,
            remediation=remediation,
        )

    @staticmethod
    def _diff_attributes(
        before: dict[str, Any], after: dict[str, Any]
    ) -> list[dict[str, Any]]:
        """Compute the list of changed attributes between before and after states."""
        changes: list[dict[str, Any]] = []
        all_keys = set(before.keys()) | set(after.keys())

        for key in sorted(all_keys):
            before_val = before.get(key)
            after_val = after.get(key)
            if before_val != after_val:
                changes.append({
                    "attribute": key,
                    "before": before_val,
                    "after": after_val,
                })

        return changes

    @staticmethod
    def _classify_severity(
        resource_type: str, changed_attributes: list[dict[str, Any]]
    ) -> DriftSeverity:
        """
        Classify drift severity based on resource type and changed attributes.

        Applies rules in priority order: resource-type matches first, then
        attribute-pattern matches. Returns the highest severity found.
        """
        max_severity = DriftSeverity.LOW

        attr_names = {a["attribute"] for a in changed_attributes}

        for rule_type, rule_attr, severity in _SEVERITY_RULES:
            if rule_type and rule_type == resource_type:
                if severity.value > max_severity.value or _severity_order(severity) > _severity_order(max_severity):
                    max_severity = severity
            elif rule_attr and rule_attr in attr_names:
                # Attribute-only rules can lower severity for tag-only changes
                if len(attr_names) == 1:
                    return severity

        return max_severity


def _severity_order(severity: DriftSeverity) -> int:
    """Return numeric ordering for severity comparison."""
    order = {
        DriftSeverity.INFO: 0,
        DriftSeverity.LOW: 1,
        DriftSeverity.MEDIUM: 2,
        DriftSeverity.HIGH: 3,
        DriftSeverity.CRITICAL: 4,
    }
    return order[severity]
