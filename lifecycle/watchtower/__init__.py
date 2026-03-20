"""
TerraForge Lifecycle Plane - Watchtower

Watchtower monitors external sources for infrastructure lifecycle events:
  - AWS changelog / deprecation notices
  - Terraform core and provider releases
  - End-of-life dates for managed services

Shared data models used across the lifecycle plane are defined here so every
sub-package can import them without circular dependencies.
"""

from __future__ import annotations

import enum
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any, Dict, List, Optional, Sequence


# ---------------------------------------------------------------------------
# Enumerations
# ---------------------------------------------------------------------------

class ChangeSource(str, enum.Enum):
    AWS_CHANGELOG = "aws_changelog"
    TERRAFORM_RELEASE = "terraform_release"
    PROVIDER_RELEASE = "provider_release"
    ENDOFLIFE_API = "endoflife_api"
    MANUAL = "manual"


class Severity(str, enum.Enum):
    CRITICAL = "critical"
    HIGH = "high"
    MEDIUM = "medium"
    LOW = "low"
    INFO = "info"


class Urgency(str, enum.Enum):
    CRITICAL = "critical"
    HIGH = "high"
    MEDIUM = "medium"
    LOW = "low"


class WaveStatus(str, enum.Enum):
    PENDING = "pending"
    ACTIVE = "active"
    COMPLETED = "completed"
    FAILED = "failed"
    ROLLED_BACK = "rolled_back"


class PRState(str, enum.Enum):
    DRAFT = "draft"
    OPEN = "open"
    MERGED = "merged"
    CLOSED = "closed"


class Environment(str, enum.Enum):
    DEV = "dev"
    STAGING = "staging"
    PRODUCTION = "production"


# ---------------------------------------------------------------------------
# Core data models
# ---------------------------------------------------------------------------

@dataclass
class Change:
    """A single lifecycle change detected by a scraper."""

    id: str = field(default_factory=lambda: uuid.uuid4().hex[:12])
    source: ChangeSource = ChangeSource.MANUAL
    title: str = ""
    description: str = ""
    url: str = ""
    published: Optional[datetime] = None
    affected_services: List[str] = field(default_factory=list)
    affected_versions: List[str] = field(default_factory=list)
    is_deprecation: bool = False
    is_eol: bool = False
    is_breaking: bool = False
    eol_date: Optional[datetime] = None
    severity: Severity = Severity.INFO
    raw: Dict[str, Any] = field(default_factory=dict)


@dataclass
class TeamImpact:
    """Impact assessment for a single team."""

    team: str = ""
    stacks_affected: List[str] = field(default_factory=list)
    resources_affected: int = 0
    environments: List[Environment] = field(default_factory=list)
    has_production: bool = False


@dataclass
class ImpactReport:
    """Full impact report produced by the analyzer."""

    change: Change = field(default_factory=Change)
    urgency: Urgency = Urgency.LOW
    days_until_eol: Optional[int] = None
    total_resources_affected: int = 0
    total_stacks_affected: int = 0
    team_impacts: List[TeamImpact] = field(default_factory=list)
    recommended_action: str = ""
    generated_at: datetime = field(default_factory=datetime.utcnow)


@dataclass
class VersionBump:
    """A single version bump in a dependency chain."""

    component: str = ""
    current_version: str = ""
    target_version: str = ""
    is_breaking: bool = False
    notes: str = ""


@dataclass
class PreFlightResult:
    """Result of a pre-flight check."""

    name: str = ""
    passed: bool = True
    message: str = ""
    details: Dict[str, Any] = field(default_factory=dict)


@dataclass
class MigrationStep:
    """A single step in a migration plan."""

    order: int = 0
    description: str = ""
    command: Optional[str] = None
    rollback_command: Optional[str] = None
    estimated_minutes: int = 0
    requires_downtime: bool = False


@dataclass
class MigrationPlan:
    """Full migration plan for a team/stack upgrade."""

    id: str = field(default_factory=lambda: uuid.uuid4().hex[:12])
    team: str = ""
    stack: str = ""
    impact_report: ImpactReport = field(default_factory=ImpactReport)
    version_bumps: List[VersionBump] = field(default_factory=list)
    steps: List[MigrationStep] = field(default_factory=list)
    pre_flight_results: List[PreFlightResult] = field(default_factory=list)
    stack_yaml_diff: str = ""
    estimated_duration_minutes: int = 0
    estimated_downtime_minutes: int = 0
    rollback_steps: List[MigrationStep] = field(default_factory=list)
    created_at: datetime = field(default_factory=datetime.utcnow)


@dataclass
class WaveTarget:
    """A single target within a rollout wave."""

    team: str = ""
    stack: str = ""
    environment: Environment = Environment.DEV
    migration_plan: Optional[MigrationPlan] = None
    pr_url: Optional[str] = None
    pr_state: PRState = PRState.DRAFT
    health_ok: Optional[bool] = None


@dataclass
class WaveState:
    """State of a single rollout wave."""

    wave_number: int = 0
    status: WaveStatus = WaveStatus.PENDING
    targets: List[WaveTarget] = field(default_factory=list)
    scheduled_at: Optional[datetime] = None
    started_at: Optional[datetime] = None
    completed_at: Optional[datetime] = None
    delay_after: timedelta = field(default_factory=lambda: timedelta(hours=1))


@dataclass
class RolloutPolicy:
    """Policy governing how upgrades are rolled out across waves."""

    name: str = ""
    wave_filters: List[Dict[str, Any]] = field(default_factory=list)
    wave_delays: List[timedelta] = field(default_factory=list)
    require_health_check: bool = True
    auto_rollback_on_failure: bool = True
    max_concurrent_prs: int = 5


@dataclass
class NotificationPayload:
    """Payload for sending notifications."""

    title: str = ""
    body: str = ""
    severity: Severity = Severity.INFO
    url: Optional[str] = None
    mentions: List[str] = field(default_factory=list)
    metadata: Dict[str, Any] = field(default_factory=dict)


__all__ = [
    "ChangeSource",
    "Severity",
    "Urgency",
    "WaveStatus",
    "PRState",
    "Environment",
    "Change",
    "TeamImpact",
    "ImpactReport",
    "VersionBump",
    "PreFlightResult",
    "MigrationStep",
    "MigrationPlan",
    "WaveTarget",
    "WaveState",
    "RolloutPolicy",
    "NotificationPayload",
]
