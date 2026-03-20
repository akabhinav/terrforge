"""
TerraForge Lifecycle Plane - Wave Scheduler

Loads a rollout policy, selects targets per wave based on filters,
schedules waves with configurable delays, and manages wave state
transitions (pending -> active -> completed/failed).
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Any, Callable, Dict, List, Optional, Sequence

from lifecycle.watchtower import (
    Environment,
    MigrationPlan,
    RolloutPolicy,
    WaveState,
    WaveStatus,
    WaveTarget,
)

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Wave filter functions
# ---------------------------------------------------------------------------

FilterFn = Callable[[WaveTarget], bool]


def _env_filter(env: Environment) -> FilterFn:
    """Return a filter that matches targets in a specific environment."""
    def _filter(target: WaveTarget) -> bool:
        return target.environment == env
    return _filter


def _team_filter(teams: Sequence[str]) -> FilterFn:
    """Return a filter that matches targets belonging to specific teams."""
    team_set = set(teams)
    def _filter(target: WaveTarget) -> bool:
        return target.team in team_set
    return _filter


# Map of well-known filter names to builder functions.
_BUILTIN_FILTERS: Dict[str, Callable[..., FilterFn]] = {
    "env": lambda params: _env_filter(Environment(params["env"])),
    "teams": lambda params: _team_filter(params["teams"]),
}


# ---------------------------------------------------------------------------
# Scheduler
# ---------------------------------------------------------------------------

class WaveScheduler:
    """Manages wave-based rollout of lifecycle upgrades."""

    def __init__(self, policy: Optional[RolloutPolicy] = None) -> None:
        self.policy = policy or RolloutPolicy(name="default")
        self.waves: List[WaveState] = []

    # ----- public API ------------------------------------------------------

    def plan_waves(self, plans: Sequence[MigrationPlan]) -> List[WaveState]:
        """
        Partition *plans* into waves according to the rollout policy.

        If the policy has no explicit wave_filters, a sensible default is
        used: dev -> staging -> production.
        """
        all_targets = self._plans_to_targets(plans)
        filters = self._resolve_filters()

        self.waves = []
        remaining = list(all_targets)

        for wave_num, filt in enumerate(filters, start=1):
            matched = [t for t in remaining if filt(t)]
            if not matched:
                continue
            remaining = [t for t in remaining if t not in matched]
            delay = (
                self.policy.wave_delays[wave_num - 1]
                if wave_num - 1 < len(self.policy.wave_delays)
                else timedelta(hours=1)
            )
            wave = WaveState(
                wave_number=wave_num,
                status=WaveStatus.PENDING,
                targets=matched,
                delay_after=delay,
            )
            self.waves.append(wave)

        # Any leftovers go into a final wave
        if remaining:
            self.waves.append(WaveState(
                wave_number=len(self.waves) + 1,
                status=WaveStatus.PENDING,
                targets=remaining,
                delay_after=timedelta(0),
            ))

        logger.info("Planned %d wave(s) with %d total target(s)", len(self.waves), len(all_targets))
        return self.waves

    def start_wave(self, wave_number: int) -> WaveState:
        """Transition a wave to ACTIVE status."""
        wave = self._get_wave(wave_number)
        if wave.status != WaveStatus.PENDING:
            raise ValueError(f"Wave {wave_number} is {wave.status.value}, expected PENDING")
        wave.status = WaveStatus.ACTIVE
        wave.started_at = datetime.utcnow()
        wave.scheduled_at = datetime.utcnow()
        logger.info("Wave %d started with %d target(s)", wave_number, len(wave.targets))
        return wave

    def complete_wave(self, wave_number: int) -> WaveState:
        """Mark a wave as COMPLETED."""
        wave = self._get_wave(wave_number)
        if wave.status != WaveStatus.ACTIVE:
            raise ValueError(f"Wave {wave_number} is {wave.status.value}, expected ACTIVE")
        wave.status = WaveStatus.COMPLETED
        wave.completed_at = datetime.utcnow()
        logger.info("Wave %d completed", wave_number)
        return wave

    def fail_wave(self, wave_number: int, reason: str = "") -> WaveState:
        """Mark a wave as FAILED."""
        wave = self._get_wave(wave_number)
        wave.status = WaveStatus.FAILED
        wave.completed_at = datetime.utcnow()
        logger.error("Wave %d failed: %s", wave_number, reason)
        return wave

    def next_pending_wave(self) -> Optional[WaveState]:
        """Return the next PENDING wave, or None if all are done."""
        for wave in self.waves:
            if wave.status == WaveStatus.PENDING:
                return wave
        return None

    def can_proceed(self, wave_number: int) -> bool:
        """
        Check if a wave can proceed.  A wave can start if all prior waves
        are COMPLETED.
        """
        for wave in self.waves:
            if wave.wave_number >= wave_number:
                break
            if wave.status != WaveStatus.COMPLETED:
                return False
        return True

    def get_status_summary(self) -> Dict[str, Any]:
        """Return a summary of all waves and their states."""
        return {
            "policy": self.policy.name,
            "total_waves": len(self.waves),
            "waves": [
                {
                    "wave": w.wave_number,
                    "status": w.status.value,
                    "targets": len(w.targets),
                    "started_at": w.started_at.isoformat() if w.started_at else None,
                    "completed_at": w.completed_at.isoformat() if w.completed_at else None,
                }
                for w in self.waves
            ],
        }

    # ----- internals -------------------------------------------------------

    @staticmethod
    def _plans_to_targets(plans: Sequence[MigrationPlan]) -> List[WaveTarget]:
        targets: List[WaveTarget] = []
        for plan in plans:
            # Infer environment from the impact report
            envs = []
            for ti in plan.impact_report.team_impacts:
                if ti.team == plan.team:
                    envs = ti.environments
                    break
            env = envs[0] if envs else Environment.DEV
            targets.append(WaveTarget(
                team=plan.team,
                stack=plan.stack,
                environment=env,
                migration_plan=plan,
            ))
        return targets

    def _resolve_filters(self) -> List[FilterFn]:
        """Build filter functions from the policy, or use defaults."""
        if self.policy.wave_filters:
            filters: List[FilterFn] = []
            for wf in self.policy.wave_filters:
                filter_type = wf.get("type", "")
                builder = _BUILTIN_FILTERS.get(filter_type)
                if builder:
                    filters.append(builder(wf))
                else:
                    logger.warning("Unknown wave filter type: %s", filter_type)
            if filters:
                return filters

        # Default: dev -> staging -> production
        return [
            _env_filter(Environment.DEV),
            _env_filter(Environment.STAGING),
            _env_filter(Environment.PRODUCTION),
        ]

    def _get_wave(self, wave_number: int) -> WaveState:
        for w in self.waves:
            if w.wave_number == wave_number:
                return w
        raise KeyError(f"Wave {wave_number} not found")
