"""
TerraForge Lifecycle Plane - Blast Radius Calculator

Scans Terraform state files for resources affected by a lifecycle change,
counts affected teams/stacks, and classifies by environment.
"""

from __future__ import annotations

import json
import logging
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Set

from lifecycle.watchtower import Change, Environment, TeamImpact

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# State file models
# ---------------------------------------------------------------------------

@dataclass
class StateResource:
    """A single resource instance extracted from a Terraform state file."""

    type: str = ""
    name: str = ""
    provider: str = ""
    module: str = ""
    attributes: Dict[str, Any] = field(default_factory=dict)


@dataclass
class StackMeta:
    """Metadata about a stack (team, environment, state file location)."""

    team: str = ""
    stack: str = ""
    environment: Environment = Environment.DEV
    state_path: Path = field(default_factory=lambda: Path("."))


@dataclass
class BlastRadiusResult:
    """Full blast radius assessment for a single Change."""

    change: Change = field(default_factory=Change)
    total_resources: int = 0
    total_stacks: int = 0
    team_impacts: List[TeamImpact] = field(default_factory=list)
    resource_types_affected: List[str] = field(default_factory=list)


# ---------------------------------------------------------------------------
# Calculator
# ---------------------------------------------------------------------------

class BlastRadiusCalculator:
    """Scans state files and computes the blast radius of a lifecycle change."""

    def __init__(self, stacks: Sequence[StackMeta]) -> None:
        self.stacks = list(stacks)

    # ----- public API ------------------------------------------------------

    def calculate(self, change: Change) -> BlastRadiusResult:
        """Compute blast radius of *change* across all registered stacks."""
        matchers = self._build_matchers(change)
        if not matchers:
            logger.warning("No matchers derived from change %s; blast radius is zero", change.id)
            return BlastRadiusResult(change=change)

        team_map: Dict[str, TeamImpact] = {}
        all_resource_types: Set[str] = set()
        total_resources = 0
        stacks_hit = 0

        for stack_meta in self.stacks:
            resources = self._load_state_resources(stack_meta.state_path)
            matched = [r for r in resources if self._resource_matches(r, matchers)]
            if not matched:
                continue

            stacks_hit += 1
            total_resources += len(matched)
            all_resource_types.update(r.type for r in matched)

            impact = team_map.setdefault(
                stack_meta.team,
                TeamImpact(team=stack_meta.team),
            )
            impact.stacks_affected.append(stack_meta.stack)
            impact.resources_affected += len(matched)
            if stack_meta.environment not in impact.environments:
                impact.environments.append(stack_meta.environment)
            if stack_meta.environment == Environment.PRODUCTION:
                impact.has_production = True

        return BlastRadiusResult(
            change=change,
            total_resources=total_resources,
            total_stacks=stacks_hit,
            team_impacts=list(team_map.values()),
            resource_types_affected=sorted(all_resource_types),
        )

    # ----- state file parsing ----------------------------------------------

    @staticmethod
    def _load_state_resources(state_path: Path) -> List[StateResource]:
        """Parse a terraform.tfstate JSON file and extract resources."""
        if not state_path.exists():
            logger.debug("State file not found: %s", state_path)
            return []

        try:
            data = json.loads(state_path.read_text())
        except (json.JSONDecodeError, OSError) as exc:
            logger.warning("Failed to read state file %s: %s", state_path, exc)
            return []

        resources: List[StateResource] = []
        # Terraform >= 0.13 state format
        for res in data.get("resources", []):
            res_type = res.get("type", "")
            res_name = res.get("name", "")
            provider = res.get("provider", "")
            module = res.get("module", "")
            for instance in res.get("instances", [{}]):
                attrs = instance.get("attributes", {})
                resources.append(StateResource(
                    type=res_type,
                    name=res_name,
                    provider=provider,
                    module=module,
                    attributes=attrs,
                ))
        return resources

    # ----- matching --------------------------------------------------------

    @staticmethod
    def _build_matchers(change: Change) -> List[re.Pattern[str]]:
        """Build regex patterns from the change to match against resource types and attributes."""
        patterns: List[re.Pattern[str]] = []

        # Match on affected service names (e.g. "aws_eks" -> matches "aws_eks_*" resource types)
        for svc in change.affected_services:
            # Normalise: "Amazon EKS" -> "aws_eks", "aws_lambda" stays
            token = svc.lower().replace("amazon ", "aws_").replace("aws ", "aws_").replace(" ", "_")
            patterns.append(re.compile(rf"^{re.escape(token)}", re.IGNORECASE))

        # Match on version strings in attributes (e.g. engine_version, runtime)
        for version in change.affected_versions:
            patterns.append(re.compile(re.escape(version)))

        return patterns

    @staticmethod
    def _resource_matches(resource: StateResource, matchers: List[re.Pattern[str]]) -> bool:
        """Return True if any matcher hits the resource type or attributes."""
        # Check resource type
        for pat in matchers:
            if pat.search(resource.type):
                return True

        # Check selected attribute values
        for key, val in resource.attributes.items():
            if not isinstance(val, str):
                continue
            for pat in matchers:
                if pat.search(val):
                    return True

        return False
