"""
TerraForge Size Resolver.

Maps t-shirt size labels (``small``, ``medium``, ``large``, ``xlarge``) to
concrete infrastructure values (instance types, CPU, memory, storage, IOPS).

Size profiles are loaded from ``catalog/profiles/`` as YAML files::

    blueprint: web-service
    sizes:
      small:
        instance_type: t3.small
        cpu: 2
        memory_mb: 2048
        storage_gb: 20
        iops: 3000
      medium:
        instance_type: t3.medium
        cpu: 2
        memory_mb: 4096
        storage_gb: 50
        iops: 3000
    environment_overrides:
      production:
        small:
          instance_type: t3.medium
          cpu: 2
          memory_mb: 4096
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Optional

import yaml

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------

@dataclass
class ResolvedSizes:
    """Concrete resource values for a given t-shirt size."""

    instance_type: str = ""
    cpu: int = 0
    memory_mb: int = 0
    storage_gb: int = 0
    iops: int = 0
    extra: dict[str, Any] = field(default_factory=dict)


@dataclass
class SizeProfile:
    """A loaded size profile for a single blueprint."""

    blueprint: str
    sizes: dict[str, dict[str, Any]] = field(default_factory=dict)
    environment_overrides: dict[str, dict[str, dict[str, Any]]] = field(default_factory=dict)


# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

VALID_SIZES = {"small", "medium", "large", "xlarge"}

# Sensible fallback sizes when no profile YAML exists.
DEFAULT_SIZE_PROFILES: dict[str, dict[str, Any]] = {
    "small": {
        "instance_type": "t3.small",
        "cpu": 2,
        "memory_mb": 2048,
        "storage_gb": 20,
        "iops": 3000,
    },
    "medium": {
        "instance_type": "t3.medium",
        "cpu": 2,
        "memory_mb": 4096,
        "storage_gb": 50,
        "iops": 3000,
    },
    "large": {
        "instance_type": "t3.large",
        "cpu": 2,
        "memory_mb": 8192,
        "storage_gb": 100,
        "iops": 6000,
    },
    "xlarge": {
        "instance_type": "t3.xlarge",
        "cpu": 4,
        "memory_mb": 16384,
        "storage_gb": 200,
        "iops": 10000,
    },
}


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------

class SizeResolutionError(Exception):
    """Raised when a t-shirt size cannot be resolved."""


# ---------------------------------------------------------------------------
# Resolver
# ---------------------------------------------------------------------------

class SizeResolver:
    """Resolves t-shirt sizes to concrete infrastructure values.

    Parameters
    ----------
    profiles_dir:
        Directory containing size-profile YAML files.
    """

    def __init__(self, profiles_dir: str | Path) -> None:
        self.profiles_dir = Path(profiles_dir)
        self._cache: dict[str, SizeProfile] = {}

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def resolve(
        self,
        blueprint: str,
        size: str,
        environment: Optional[str] = None,
    ) -> ResolvedSizes:
        """Resolve a t-shirt size to concrete resource values.

        Resolution order (highest precedence first):
          1. Per-environment override for the blueprint
          2. Base size for the blueprint
          3. Built-in default size profile

        Parameters
        ----------
        blueprint:
            Blueprint name used to locate the correct size profile.
        size:
            T-shirt size label (``small``, ``medium``, ``large``, ``xlarge``).
        environment:
            Optional environment name for per-environment overrides.

        Returns
        -------
        ResolvedSizes

        Raises
        ------
        SizeResolutionError
            If the size label is invalid.
        """
        size_lower = size.strip().lower()
        if size_lower not in VALID_SIZES:
            raise SizeResolutionError(
                f"Invalid size '{size}'. Must be one of: {sorted(VALID_SIZES)}"
            )

        profile = self._load_profile(blueprint)

        # Start from built-in defaults.
        base_values = dict(DEFAULT_SIZE_PROFILES.get(size_lower, {}))

        # Layer blueprint-specific sizes.
        if profile and size_lower in profile.sizes:
            base_values = self._merge(base_values, profile.sizes[size_lower])

        # Layer per-environment overrides.
        if (
            profile
            and environment
            and environment in profile.environment_overrides
            and size_lower in profile.environment_overrides[environment]
        ):
            base_values = self._merge(
                base_values,
                profile.environment_overrides[environment][size_lower],
            )

        # Extract well-known keys; put the rest into `extra`.
        well_known = {"instance_type", "cpu", "memory_mb", "storage_gb", "iops"}
        extra = {k: v for k, v in base_values.items() if k not in well_known}

        return ResolvedSizes(
            instance_type=str(base_values.get("instance_type", "")),
            cpu=int(base_values.get("cpu", 0)),
            memory_mb=int(base_values.get("memory_mb", 0)),
            storage_gb=int(base_values.get("storage_gb", 0)),
            iops=int(base_values.get("iops", 0)),
            extra=extra,
        )

    def list_sizes(self, blueprint: str) -> dict[str, dict[str, Any]]:
        """Return all size definitions for a blueprint (including defaults)."""
        profile = self._load_profile(blueprint)
        result: dict[str, dict[str, Any]] = {}
        for size_name in VALID_SIZES:
            base = dict(DEFAULT_SIZE_PROFILES.get(size_name, {}))
            if profile and size_name in profile.sizes:
                base = self._merge(base, profile.sizes[size_name])
            result[size_name] = base
        return result

    # ------------------------------------------------------------------
    # Internal
    # ------------------------------------------------------------------

    def _load_profile(self, blueprint: str) -> Optional[SizeProfile]:
        """Load and cache a size profile for *blueprint*."""
        if blueprint in self._cache:
            return self._cache[blueprint]

        candidates = [
            self.profiles_dir / f"{blueprint}.yaml",
            self.profiles_dir / f"{blueprint}.yml",
            self.profiles_dir / f"{blueprint.replace('-', '_')}.yaml",
        ]

        path: Optional[Path] = None
        for candidate in candidates:
            if candidate.is_file():
                path = candidate
                break

        if path is None:
            logger.info(
                "No size profile found for blueprint '%s'; using built-in defaults.",
                blueprint,
            )
            self._cache[blueprint] = None  # type: ignore[assignment]
            return None

        try:
            raw = self._load_yaml(path)
        except Exception as exc:
            raise SizeResolutionError(
                f"Failed to read size profile {path}: {exc}"
            ) from exc

        profile = SizeProfile(
            blueprint=raw.get("blueprint", blueprint),
            sizes=raw.get("sizes", {}),
            environment_overrides=raw.get("environment_overrides", {}),
        )
        self._cache[blueprint] = profile
        return profile

    @staticmethod
    def _merge(base: dict[str, Any], override: dict[str, Any]) -> dict[str, Any]:
        """Shallow merge *override* into *base*."""
        result = dict(base)
        result.update(override)
        return result

    @staticmethod
    def _load_yaml(path: Path) -> dict[str, Any]:
        """Load a YAML file and return its content as a dict."""
        with open(path, "r", encoding="utf-8") as fh:
            data = yaml.safe_load(fh)
        if not isinstance(data, dict):
            raise SizeResolutionError(f"Expected mapping at top level in {path}")
        return data
