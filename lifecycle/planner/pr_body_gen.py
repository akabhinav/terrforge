"""
TerraForge Lifecycle Plane - PR Body Generator

Generates markdown Pull Request descriptions that include migration steps,
breaking changes, rollback instructions, pre-flight results, estimated
duration, and downtime information.
"""

from __future__ import annotations

import logging
from datetime import datetime
from typing import List, Optional

from lifecycle.watchtower import (
    MigrationPlan,
    MigrationStep,
    PreFlightResult,
    Urgency,
    VersionBump,
)

logger = logging.getLogger(__name__)

_URGENCY_BADGE = {
    Urgency.CRITICAL: "![critical](https://img.shields.io/badge/urgency-CRITICAL-red)",
    Urgency.HIGH: "![high](https://img.shields.io/badge/urgency-HIGH-orange)",
    Urgency.MEDIUM: "![medium](https://img.shields.io/badge/urgency-MEDIUM-yellow)",
    Urgency.LOW: "![low](https://img.shields.io/badge/urgency-LOW-blue)",
}


class PRBodyGenerator:
    """Generates markdown PR bodies from a MigrationPlan."""

    def __init__(self, include_diff: bool = True, include_rollback: bool = True) -> None:
        self.include_diff = include_diff
        self.include_rollback = include_rollback

    # ----- public API ------------------------------------------------------

    def generate(self, plan: MigrationPlan) -> str:
        """Return a complete markdown PR body for the given migration plan."""
        sections: List[str] = [
            self._header(plan),
            self._summary(plan),
            self._version_changes(plan),
            self._breaking_changes(plan),
            self._migration_steps(plan),
            self._preflight_results(plan),
            self._duration_and_downtime(plan),
        ]

        if self.include_diff and plan.stack_yaml_diff:
            sections.append(self._diff_section(plan))

        if self.include_rollback and plan.rollback_steps:
            sections.append(self._rollback_section(plan))

        sections.append(self._footer(plan))

        return "\n\n".join(s for s in sections if s)

    # ----- sections --------------------------------------------------------

    @staticmethod
    def _header(plan: MigrationPlan) -> str:
        urgency = plan.impact_report.urgency
        badge = _URGENCY_BADGE.get(urgency, "")
        title = plan.impact_report.change.title or "Lifecycle Upgrade"
        return f"## {title}\n\n{badge}"

    @staticmethod
    def _summary(plan: MigrationPlan) -> str:
        report = plan.impact_report
        lines = [
            "### Summary",
            "",
            f"- **Team:** {plan.team}",
            f"- **Stack:** {plan.stack}",
            f"- **Urgency:** {report.urgency.value}",
            f"- **Resources affected:** {report.total_resources_affected}",
            f"- **Stacks affected:** {report.total_stacks_affected}",
        ]
        if report.days_until_eol is not None:
            lines.append(f"- **Days until EOL:** {report.days_until_eol}")
        if report.recommended_action:
            lines.append(f"- **Recommended action:** {report.recommended_action}")
        return "\n".join(lines)

    @staticmethod
    def _version_changes(plan: MigrationPlan) -> str:
        if not plan.version_bumps:
            return ""
        lines = ["### Version Changes", "", "| Component | Current | Target | Breaking |", "| --- | --- | --- | --- |"]
        for vb in plan.version_bumps:
            breaking = "Yes" if vb.is_breaking else "No"
            lines.append(f"| {vb.component} | {vb.current_version} | {vb.target_version} | {breaking} |")
        return "\n".join(lines)

    @staticmethod
    def _breaking_changes(plan: MigrationPlan) -> str:
        breaking = [vb for vb in plan.version_bumps if vb.is_breaking]
        if not breaking:
            return ""
        lines = [
            "### Breaking Changes",
            "",
            "> **Warning:** This upgrade includes breaking changes. Review carefully before merging.",
            "",
        ]
        for vb in breaking:
            lines.append(f"- **{vb.component}** {vb.current_version} -> {vb.target_version}")
            if vb.notes:
                lines.append(f"  - {vb.notes}")
        return "\n".join(lines)

    @staticmethod
    def _migration_steps(plan: MigrationPlan) -> str:
        if not plan.steps:
            return ""
        lines = ["### Migration Steps", ""]
        for step in plan.steps:
            downtime_flag = " (requires downtime)" if step.requires_downtime else ""
            lines.append(f"{step.order}. {step.description}{downtime_flag}")
            if step.command:
                lines.append(f"   ```bash\n   {step.command}\n   ```")
            lines.append(f"   *Estimated: {step.estimated_minutes} min*")
            lines.append("")
        return "\n".join(lines)

    @staticmethod
    def _preflight_results(plan: MigrationPlan) -> str:
        if not plan.pre_flight_results:
            return ""
        lines = ["### Pre-flight Check Results", ""]
        all_passed = all(r.passed for r in plan.pre_flight_results)
        if all_passed:
            lines.append("All pre-flight checks passed.")
        else:
            lines.append("> **Note:** Some pre-flight checks failed. Review before proceeding.")
        lines.append("")
        lines.append("| Check | Status | Message |")
        lines.append("| --- | --- | --- |")
        for r in plan.pre_flight_results:
            status = "Passed" if r.passed else "**FAILED**"
            lines.append(f"| {r.name} | {status} | {r.message} |")
        return "\n".join(lines)

    @staticmethod
    def _duration_and_downtime(plan: MigrationPlan) -> str:
        lines = [
            "### Estimated Duration",
            "",
            f"- **Total duration:** {plan.estimated_duration_minutes} minutes",
            f"- **Expected downtime:** {plan.estimated_downtime_minutes} minutes",
        ]
        if plan.estimated_downtime_minutes == 0:
            lines.append("- This upgrade is expected to be zero-downtime.")
        return "\n".join(lines)

    @staticmethod
    def _diff_section(plan: MigrationPlan) -> str:
        return (
            "### stack.yaml Changes\n\n"
            "<details>\n"
            "<summary>Click to expand diff</summary>\n\n"
            f"```diff\n{plan.stack_yaml_diff}\n```\n\n"
            "</details>"
        )

    @staticmethod
    def _rollback_section(plan: MigrationPlan) -> str:
        lines = [
            "### Rollback Instructions",
            "",
            "If issues are detected after applying this upgrade, execute the following steps:",
            "",
        ]
        for step in plan.rollback_steps:
            lines.append(f"{step.order}. {step.description}")
            if step.command:
                lines.append(f"   ```bash\n   {step.command}\n   ```")
            lines.append("")
        return "\n".join(lines)

    @staticmethod
    def _footer(plan: MigrationPlan) -> str:
        now = datetime.utcnow().strftime("%Y-%m-%d %H:%M UTC")
        return (
            "---\n"
            f"*Generated by TerraForge Lifecycle Planner at {now}*\n"
            f"*Plan ID: {plan.id}*"
        )
