"""
TerraForge Lifecycle Plane - Urgency Scorer

Calculates urgency for lifecycle changes based on days until EOL,
breaking-change severity, and blast radius.  Produces an ImpactReport.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from datetime import datetime
from typing import List, Optional

from lifecycle.watchtower import (
    Change,
    ImpactReport,
    Severity,
    TeamImpact,
    Urgency,
)
from lifecycle.analyzer.blast_radius import BlastRadiusResult

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Scoring configuration
# ---------------------------------------------------------------------------

@dataclass
class ScoringWeights:
    """Tunable weights for urgency calculation."""

    eol_days_critical: int = 30
    eol_days_high: int = 90
    eol_days_medium: int = 180
    breaking_change_bonus: int = 25
    production_bonus: int = 20
    resource_count_high: int = 50
    resource_count_medium: int = 10


# ---------------------------------------------------------------------------
# Scorer
# ---------------------------------------------------------------------------

class UrgencyScorer:
    """Computes urgency scores and produces ImpactReports."""

    def __init__(self, weights: Optional[ScoringWeights] = None) -> None:
        self.weights = weights or ScoringWeights()

    # ----- public API ------------------------------------------------------

    def score(
        self,
        change: Change,
        blast: BlastRadiusResult,
    ) -> ImpactReport:
        """Generate a full ImpactReport for *change* given its blast radius."""
        days_until_eol = self._days_until_eol(change)
        raw_score = self._compute_raw_score(change, blast, days_until_eol)
        urgency = self._score_to_urgency(raw_score)
        recommendation = self._generate_recommendation(change, urgency, days_until_eol)

        return ImpactReport(
            change=change,
            urgency=urgency,
            days_until_eol=days_until_eol,
            total_resources_affected=blast.total_resources,
            total_stacks_affected=blast.total_stacks,
            team_impacts=blast.team_impacts,
            recommended_action=recommendation,
            generated_at=datetime.utcnow(),
        )

    def batch_score(
        self,
        items: List[tuple[Change, BlastRadiusResult]],
    ) -> List[ImpactReport]:
        """Score multiple changes and return sorted by urgency (most urgent first)."""
        reports = [self.score(change, blast) for change, blast in items]
        urgency_order = {Urgency.CRITICAL: 0, Urgency.HIGH: 1, Urgency.MEDIUM: 2, Urgency.LOW: 3}
        reports.sort(key=lambda r: urgency_order.get(r.urgency, 99))
        return reports

    # ----- internals -------------------------------------------------------

    @staticmethod
    def _days_until_eol(change: Change) -> Optional[int]:
        if change.eol_date is None:
            return None
        delta = change.eol_date - datetime.utcnow()
        return max(delta.days, 0)

    def _compute_raw_score(
        self,
        change: Change,
        blast: BlastRadiusResult,
        days_until_eol: Optional[int],
    ) -> int:
        """Produce a numeric score (higher = more urgent)."""
        w = self.weights
        score = 0

        # EOL proximity
        if days_until_eol is not None:
            if days_until_eol <= w.eol_days_critical:
                score += 100
            elif days_until_eol <= w.eol_days_high:
                score += 70
            elif days_until_eol <= w.eol_days_medium:
                score += 40
            else:
                score += 10

        # Already EOL
        if change.is_eol:
            score += 50

        # Breaking change
        if change.is_breaking:
            score += w.breaking_change_bonus

        # Severity baseline
        severity_scores = {
            Severity.CRITICAL: 40,
            Severity.HIGH: 30,
            Severity.MEDIUM: 15,
            Severity.LOW: 5,
            Severity.INFO: 0,
        }
        score += severity_scores.get(change.severity, 0)

        # Blast radius
        if blast.total_resources >= w.resource_count_high:
            score += 30
        elif blast.total_resources >= w.resource_count_medium:
            score += 15

        # Production exposure
        has_prod = any(ti.has_production for ti in blast.team_impacts)
        if has_prod:
            score += w.production_bonus

        return score

    @staticmethod
    def _score_to_urgency(score: int) -> Urgency:
        if score >= 120:
            return Urgency.CRITICAL
        if score >= 80:
            return Urgency.HIGH
        if score >= 40:
            return Urgency.MEDIUM
        return Urgency.LOW

    @staticmethod
    def _generate_recommendation(
        change: Change,
        urgency: Urgency,
        days_until_eol: Optional[int],
    ) -> str:
        parts: List[str] = []

        if urgency == Urgency.CRITICAL:
            parts.append("IMMEDIATE ACTION REQUIRED.")
        elif urgency == Urgency.HIGH:
            parts.append("Action required within this sprint.")
        elif urgency == Urgency.MEDIUM:
            parts.append("Plan migration within the next quarter.")
        else:
            parts.append("Track for future planning.")

        if days_until_eol is not None:
            if days_until_eol <= 0:
                parts.append("Resource has already reached end of life.")
            else:
                parts.append(f"{days_until_eol} day(s) until end of life.")

        if change.is_breaking:
            parts.append("Breaking changes detected; review upgrade guide before proceeding.")

        if change.is_deprecation:
            parts.append("Deprecated resource/version; begin migration planning.")

        return " ".join(parts)
