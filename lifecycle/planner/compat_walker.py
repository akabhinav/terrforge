"""
TerraForge Lifecycle Plane - Compatibility Matrix Walker

Loads a compatibility matrix for a resource type, resolves all
co-dependencies needed for a version upgrade, identifies required
addon/provider version bumps, and returns an ordered dependency chain.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Set, Tuple

from lifecycle.watchtower import VersionBump

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Compatibility matrix data model
# ---------------------------------------------------------------------------

@dataclass
class CompatEntry:
    """A single row in a compatibility matrix."""

    component: str = ""
    version: str = ""
    requires: Dict[str, str] = field(default_factory=dict)
    # requires maps dependency_name -> minimum_version
    breaking_from: Optional[str] = None  # version from which this is breaking
    notes: str = ""


@dataclass
class CompatMatrix:
    """Full compatibility matrix for a product / resource type."""

    product: str = ""
    entries: List[CompatEntry] = field(default_factory=list)

    def get_entry(self, component: str, version: str) -> Optional[CompatEntry]:
        """Find a specific entry by component and version."""
        for entry in self.entries:
            if entry.component == component and entry.version == version:
                return entry
        return None

    def versions_for(self, component: str) -> List[str]:
        """Return all known versions for a component, in listed order."""
        return [e.version for e in self.entries if e.component == component]


# ---------------------------------------------------------------------------
# Walker
# ---------------------------------------------------------------------------

class CompatWalker:
    """Walks a compatibility matrix to resolve the full dependency chain."""

    def __init__(self, matrix_dir: Optional[Path] = None) -> None:
        self.matrix_dir = matrix_dir or Path(".terrforge/compat")
        self._cache: Dict[str, CompatMatrix] = {}

    # ----- public API ------------------------------------------------------

    def resolve(
        self,
        component: str,
        current_version: str,
        target_version: str,
    ) -> List[VersionBump]:
        """
        Resolve the ordered list of VersionBumps needed to move *component*
        from *current_version* to *target_version*, including co-dependencies.
        """
        matrix = self._load_matrix(component)
        if matrix is None:
            logger.warning("No compatibility matrix found for %s", component)
            return [VersionBump(
                component=component,
                current_version=current_version,
                target_version=target_version,
            )]

        # Build the dependency chain via BFS
        bumps: List[VersionBump] = []
        visited: Set[Tuple[str, str]] = set()
        queue: List[Tuple[str, str, str]] = [(component, current_version, target_version)]

        while queue:
            comp, cur, tgt = queue.pop(0)
            key = (comp, tgt)
            if key in visited:
                continue
            visited.add(key)

            entry = matrix.get_entry(comp, tgt)
            is_breaking = False
            if entry and entry.breaking_from:
                is_breaking = self._version_in_range(cur, entry.breaking_from, tgt)

            bumps.append(VersionBump(
                component=comp,
                current_version=cur,
                target_version=tgt,
                is_breaking=is_breaking,
                notes=entry.notes if entry else "",
            ))

            # Enqueue co-dependencies
            if entry:
                for dep_name, min_ver in entry.requires.items():
                    dep_key = (dep_name, min_ver)
                    if dep_key not in visited:
                        # Determine the current version of the dependency (if we know it)
                        dep_current = self._infer_current(dep_name, matrix)
                        queue.append((dep_name, dep_current, min_ver))

        # Sort: dependencies first (reverse of discovery order), then the primary component last.
        bumps = self._topological_sort(bumps, component)
        return bumps

    def load_matrix(self, product: str) -> Optional[CompatMatrix]:
        """Public accessor to load and cache a compatibility matrix."""
        return self._load_matrix(product)

    # ----- internals -------------------------------------------------------

    def _load_matrix(self, product: str) -> Optional[CompatMatrix]:
        if product in self._cache:
            return self._cache[product]

        path = self._matrix_path(product)
        if not path.exists():
            return None

        try:
            raw = json.loads(path.read_text())
            matrix = self._parse_matrix(product, raw)
            self._cache[product] = matrix
            return matrix
        except (json.JSONDecodeError, KeyError, TypeError) as exc:
            logger.error("Failed to parse compat matrix for %s: %s", product, exc)
            return None

    def _matrix_path(self, product: str) -> Path:
        safe_name = product.lower().replace(" ", "_").replace("/", "_")
        return self.matrix_dir / f"{safe_name}.json"

    @staticmethod
    def _parse_matrix(product: str, raw: Any) -> CompatMatrix:
        entries: List[CompatEntry] = []
        for item in raw.get("entries", []):
            entries.append(CompatEntry(
                component=item.get("component", product),
                version=item.get("version", ""),
                requires=item.get("requires", {}),
                breaking_from=item.get("breaking_from"),
                notes=item.get("notes", ""),
            ))
        return CompatMatrix(product=product, entries=entries)

    @staticmethod
    def _infer_current(dep_name: str, matrix: CompatMatrix) -> str:
        """Best-effort: return the earliest known version for a dependency."""
        versions = matrix.versions_for(dep_name)
        return versions[0] if versions else ""

    @staticmethod
    def _version_in_range(current: str, breaking_from: str, target: str) -> bool:
        """Check if current < breaking_from <= target (simplified semver)."""
        def to_tuple(v: str) -> Tuple[int, ...]:
            parts: list[int] = []
            for seg in v.lstrip("v").split("."):
                try:
                    parts.append(int(seg))
                except ValueError:
                    parts.append(0)
            return tuple(parts)

        c, b, t = to_tuple(current), to_tuple(breaking_from), to_tuple(target)
        return c < b <= t

    @staticmethod
    def _topological_sort(bumps: List[VersionBump], primary: str) -> List[VersionBump]:
        """
        Simple sort: dependencies (non-primary) first, primary component last.
        Preserves relative order within each group.
        """
        deps = [b for b in bumps if b.component != primary]
        primary_bumps = [b for b in bumps if b.component == primary]
        return deps + primary_bumps
