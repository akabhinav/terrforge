"""
TerraForge Lifecycle Plane - Migration Plan Generator

Generates per-team migration plans with ordered upgrade steps (control
plane first, then data plane), pre-flight checks, stack.yaml diffs,
and estimated durations.
"""

from __future__ import annotations

import copy
import difflib
import logging
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence

import yaml  # type: ignore[import-untyped]

from lifecycle.watchtower import (
    ImpactReport,
    MigrationPlan,
    MigrationStep,
    PreFlightResult,
    TeamImpact,
    VersionBump,
)
from lifecycle.planner.compat_walker import CompatWalker, CompatMatrix

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------

PreFlightCheck = Callable[[str, str, Dict[str, Any]], PreFlightResult]


def _check_provider_constraint(team: str, stack: str, ctx: Dict[str, Any]) -> PreFlightResult:
    """Verify that the provider version constraint in the stack allows the target version."""
    target = ctx.get("target_provider_version", "")
    current_constraint = ctx.get("current_provider_constraint", "")
    if not target or not current_constraint:
        return PreFlightResult(name="provider_constraint", passed=True, message="No constraint to check")

    # Simplified check: if the target major differs from constraint, fail.
    target_major = target.split(".")[0] if target else ""
    constraint_major = current_constraint.lstrip("~>=<! ").split(".")[0] if current_constraint else ""
    if target_major and constraint_major and target_major != constraint_major:
        return PreFlightResult(
            name="provider_constraint",
            passed=False,
            message=f"Provider constraint '{current_constraint}' may not accept target {target}",
            details={"target": target, "constraint": current_constraint},
        )
    return PreFlightResult(name="provider_constraint", passed=True, message="Constraint compatible")


def _check_terraform_version(team: str, stack: str, ctx: Dict[str, Any]) -> PreFlightResult:
    """Verify Terraform core version meets minimum required."""
    required = ctx.get("required_tf_version", "")
    current = ctx.get("current_tf_version", "")
    if not required or not current:
        return PreFlightResult(name="terraform_version", passed=True, message="No version requirement")

    if _semver_lt(current, required):
        return PreFlightResult(
            name="terraform_version",
            passed=False,
            message=f"Terraform {current} is below required {required}",
            details={"current": current, "required": required},
        )
    return PreFlightResult(name="terraform_version", passed=True, message="Terraform version OK")


def _check_state_not_locked(team: str, stack: str, ctx: Dict[str, Any]) -> PreFlightResult:
    """Check that the remote state is not locked."""
    locked = ctx.get("state_locked", False)
    if locked:
        return PreFlightResult(
            name="state_lock",
            passed=False,
            message=f"State for {team}/{stack} is currently locked",
        )
    return PreFlightResult(name="state_lock", passed=True, message="State unlocked")


DEFAULT_PREFLIGHT_CHECKS: List[PreFlightCheck] = [
    _check_provider_constraint,
    _check_terraform_version,
    _check_state_not_locked,
]


# ---------------------------------------------------------------------------
# Duration estimator
# ---------------------------------------------------------------------------

# Base minutes per step type (rough heuristics).
_STEP_DURATION: Dict[str, int] = {
    "control_plane_upgrade": 15,
    "data_plane_upgrade": 10,
    "provider_upgrade": 5,
    "terraform_upgrade": 10,
    "addon_upgrade": 8,
    "validation": 5,
    "apply": 10,
}


# ---------------------------------------------------------------------------
# Migration Plan Generator
# ---------------------------------------------------------------------------

class MigrationPlanGenerator:
    """Generates migration plans for affected teams/stacks."""

    def __init__(
        self,
        compat_walker: Optional[CompatWalker] = None,
        preflight_checks: Optional[List[PreFlightCheck]] = None,
        stack_dir: Optional[Path] = None,
    ) -> None:
        self.compat_walker = compat_walker or CompatWalker()
        self.preflight_checks = preflight_checks or DEFAULT_PREFLIGHT_CHECKS
        self.stack_dir = stack_dir or Path("stacks")

    # ----- public API ------------------------------------------------------

    def generate(
        self,
        report: ImpactReport,
        team_impact: TeamImpact,
        context: Optional[Dict[str, Any]] = None,
    ) -> MigrationPlan:
        """Generate a full migration plan for a single team."""
        ctx = context or {}
        plan = MigrationPlan(
            team=team_impact.team,
            impact_report=report,
        )

        # Resolve dependency chain via compat walker
        version_bumps = self._resolve_version_bumps(report, ctx)
        plan.version_bumps = version_bumps

        # Generate ordered steps
        plan.steps = self._generate_steps(version_bumps, team_impact)

        # Generate rollback steps (reverse order)
        plan.rollback_steps = self._generate_rollback_steps(version_bumps, team_impact)

        # Run pre-flight checks for each affected stack
        for stack_name in team_impact.stacks_affected:
            plan.stack = stack_name
            preflight_ctx = {**ctx, "team": team_impact.team, "stack": stack_name}
            for check_fn in self.preflight_checks:
                try:
                    result = check_fn(team_impact.team, stack_name, preflight_ctx)
                    plan.pre_flight_results.append(result)
                except Exception as exc:
                    plan.pre_flight_results.append(PreFlightResult(
                        name=type(check_fn).__name__,
                        passed=False,
                        message=f"Pre-flight check failed with error: {exc}",
                    ))

        # Generate stack.yaml diff
        if team_impact.stacks_affected:
            plan.stack = team_impact.stacks_affected[0]
            plan.stack_yaml_diff = self._generate_stack_diff(
                team_impact.team,
                plan.stack,
                version_bumps,
            )

        # Estimate duration
        plan.estimated_duration_minutes = sum(s.estimated_minutes for s in plan.steps)
        plan.estimated_downtime_minutes = sum(
            s.estimated_minutes for s in plan.steps if s.requires_downtime
        )

        plan.created_at = datetime.utcnow()
        return plan

    def generate_batch(
        self,
        report: ImpactReport,
        context: Optional[Dict[str, Any]] = None,
    ) -> List[MigrationPlan]:
        """Generate migration plans for all affected teams in the report."""
        plans: List[MigrationPlan] = []
        for team_impact in report.team_impacts:
            try:
                plan = self.generate(report, team_impact, context)
                plans.append(plan)
            except Exception:
                logger.exception(
                    "Failed to generate migration plan for team %s",
                    team_impact.team,
                )
        return plans

    # ----- version bumps ---------------------------------------------------

    def _resolve_version_bumps(
        self,
        report: ImpactReport,
        ctx: Dict[str, Any],
    ) -> List[VersionBump]:
        """Use compat walker to resolve required version bumps."""
        change = report.change
        bumps: List[VersionBump] = []

        for svc in change.affected_services:
            for target_ver in change.affected_versions:
                current_ver = ctx.get(f"current_{svc}_version", "")
                try:
                    chain = self.compat_walker.resolve(svc, current_ver, target_ver)
                    bumps.extend(chain)
                except Exception:
                    logger.debug("Compat walker could not resolve %s %s->%s", svc, current_ver, target_ver)
                    bumps.append(VersionBump(
                        component=svc,
                        current_version=current_ver,
                        target_version=target_ver,
                        is_breaking=change.is_breaking,
                    ))

        return bumps

    # ----- step generation -------------------------------------------------

    @staticmethod
    def _generate_steps(
        version_bumps: List[VersionBump],
        team_impact: TeamImpact,
    ) -> List[MigrationStep]:
        """Generate ordered migration steps: control plane first, then data plane."""
        steps: List[MigrationStep] = []
        order = 0

        # Control plane upgrades first
        control_plane = [vb for vb in version_bumps if _is_control_plane(vb.component)]
        data_plane = [vb for vb in version_bumps if not _is_control_plane(vb.component)]

        for vb in control_plane:
            order += 1
            dur = _STEP_DURATION.get("control_plane_upgrade", 15)
            steps.append(MigrationStep(
                order=order,
                description=f"Upgrade {vb.component} control plane: {vb.current_version} -> {vb.target_version}",
                command=f"terrforge upgrade {vb.component} --version {vb.target_version} --control-plane",
                rollback_command=f"terrforge upgrade {vb.component} --version {vb.current_version} --control-plane",
                estimated_minutes=dur,
                requires_downtime=False,
            ))

        for vb in data_plane:
            order += 1
            dur = _STEP_DURATION.get("data_plane_upgrade", 10)
            steps.append(MigrationStep(
                order=order,
                description=f"Upgrade {vb.component}: {vb.current_version} -> {vb.target_version}",
                command=f"terrforge upgrade {vb.component} --version {vb.target_version}",
                rollback_command=f"terrforge upgrade {vb.component} --version {vb.current_version}",
                estimated_minutes=dur,
                requires_downtime=vb.is_breaking,
            ))

        # Validation step
        order += 1
        steps.append(MigrationStep(
            order=order,
            description="Run post-upgrade validation",
            command="terrforge validate --all",
            estimated_minutes=_STEP_DURATION.get("validation", 5),
            requires_downtime=False,
        ))

        # Apply step
        for stack_name in team_impact.stacks_affected:
            order += 1
            steps.append(MigrationStep(
                order=order,
                description=f"Apply changes to stack {stack_name}",
                command=f"terrforge apply --stack {stack_name} --auto-approve",
                rollback_command=f"terrforge apply --stack {stack_name} --revert --auto-approve",
                estimated_minutes=_STEP_DURATION.get("apply", 10),
                requires_downtime=False,
            ))

        return steps

    @staticmethod
    def _generate_rollback_steps(
        version_bumps: List[VersionBump],
        team_impact: TeamImpact,
    ) -> List[MigrationStep]:
        """Generate rollback steps (reverse of migration)."""
        steps: List[MigrationStep] = []
        order = 0

        # Rollback stacks first
        for stack_name in reversed(team_impact.stacks_affected):
            order += 1
            steps.append(MigrationStep(
                order=order,
                description=f"Revert stack {stack_name} to previous state",
                command=f"terrforge apply --stack {stack_name} --revert --auto-approve",
                estimated_minutes=10,
                requires_downtime=False,
            ))

        # Rollback version bumps in reverse
        for vb in reversed(version_bumps):
            order += 1
            steps.append(MigrationStep(
                order=order,
                description=f"Rollback {vb.component}: {vb.target_version} -> {vb.current_version}",
                command=f"terrforge upgrade {vb.component} --version {vb.current_version}",
                estimated_minutes=10,
                requires_downtime=vb.is_breaking,
            ))

        return steps

    # ----- stack.yaml diff -------------------------------------------------

    def _generate_stack_diff(
        self,
        team: str,
        stack: str,
        version_bumps: List[VersionBump],
    ) -> str:
        """Generate a unified diff of what the stack.yaml changes would look like."""
        stack_path = self.stack_dir / team / stack / "stack.yaml"
        if not stack_path.exists():
            logger.debug("stack.yaml not found at %s; generating synthetic diff", stack_path)
            return self._synthetic_diff(version_bumps)

        try:
            original = stack_path.read_text()
            data = yaml.safe_load(original)
        except Exception as exc:
            logger.warning("Failed to parse %s: %s", stack_path, exc)
            return self._synthetic_diff(version_bumps)

        modified_data = copy.deepcopy(data)
        self._apply_bumps_to_yaml(modified_data, version_bumps)

        modified_text = yaml.dump(modified_data, default_flow_style=False, sort_keys=False)
        diff_lines = difflib.unified_diff(
            original.splitlines(keepends=True),
            modified_text.splitlines(keepends=True),
            fromfile=f"a/{stack_path}",
            tofile=f"b/{stack_path}",
        )
        return "".join(diff_lines)

    @staticmethod
    def _apply_bumps_to_yaml(data: Dict[str, Any], bumps: List[VersionBump]) -> None:
        """Mutate a parsed stack.yaml dict to reflect version bumps."""
        # Convention: versions live under data["components"][component]["version"]
        components = data.setdefault("components", {})
        for vb in bumps:
            comp = components.setdefault(vb.component, {})
            comp["version"] = vb.target_version

    @staticmethod
    def _synthetic_diff(bumps: List[VersionBump]) -> str:
        """Generate a human-readable diff when no real stack.yaml exists."""
        lines = ["# Synthetic diff (no stack.yaml found)", ""]
        for vb in bumps:
            lines.append(f"- {vb.component}: {vb.current_version}")
            lines.append(f"+ {vb.component}: {vb.target_version}")
        return "\n".join(lines)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_CONTROL_PLANE_TOKENS = {"eks", "rds", "msk", "opensearch", "elasticache", "control_plane"}


def _is_control_plane(component: str) -> bool:
    lower = component.lower()
    return any(tok in lower for tok in _CONTROL_PLANE_TOKENS)


def _semver_lt(a: str, b: str) -> bool:
    """Return True if semver *a* < semver *b* (simplified)."""
    def parts(v: str) -> tuple[int, ...]:
        segs = v.lstrip("v").split(".")
        result: list[int] = []
        for s in segs:
            try:
                result.append(int(s))
            except ValueError:
                result.append(0)
        return tuple(result)

    return parts(a) < parts(b)
