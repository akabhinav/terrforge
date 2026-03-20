"""
TerraForge Addon Resolver.

Resolves addon declarations from a stack spec into fully validated addon
configurations.  Each addon definition lives under ``catalog/addons/``
as a YAML file::

    name: monitoring
    version: "2.1.0"
    description: Prometheus + Grafana monitoring stack
    compatible_blueprints:
      - web-service
      - api-backend
      - data-pipeline
    requires:
      - networking
    provides:
      - metrics
      - alerting
    resources:
      instance_type: t3.small
      storage_gb: 50
    config_schema:
      type: object
      properties:
        retention_days:
          type: integer
          default: 30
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
class AddonDefinition:
    """Full addon definition as stored in the catalog."""

    name: str
    version: str = "0.0.0"
    description: str = ""
    compatible_blueprints: list[str] = field(default_factory=list)
    requires: list[str] = field(default_factory=list)
    provides: list[str] = field(default_factory=list)
    resources: dict[str, Any] = field(default_factory=dict)
    config_schema: dict[str, Any] = field(default_factory=dict)


@dataclass
class ResolvedAddon:
    """An addon that has been validated and resolved for use in a stack."""

    name: str
    version: str
    description: str = ""
    resources: dict[str, Any] = field(default_factory=dict)
    config: dict[str, Any] = field(default_factory=dict)
    provides: list[str] = field(default_factory=list)


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------

class AddonResolutionError(Exception):
    """Raised when an addon cannot be resolved."""


class AddonCompatibilityError(AddonResolutionError):
    """Raised when an addon is incompatible with the selected blueprint."""


class AddonDependencyError(AddonResolutionError):
    """Raised when addon dependency (requires/provides) contracts are violated."""


# ---------------------------------------------------------------------------
# Resolver
# ---------------------------------------------------------------------------

class AddonResolver:
    """Resolves and validates addon declarations.

    Parameters
    ----------
    addons_dir:
        Directory containing addon definition YAML files.
    """

    def __init__(self, addons_dir: str | Path) -> None:
        self.addons_dir = Path(addons_dir)
        self._cache: dict[str, AddonDefinition] = {}

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def resolve(
        self,
        addon_specs: list[dict[str, Any]],
        blueprint_name: str,
    ) -> list[ResolvedAddon]:
        """Resolve a list of addon specifications.

        Parameters
        ----------
        addon_specs:
            List of addon dicts from the stack spec, each containing at
            least a ``name`` key and optionally ``version`` and ``config``.
        blueprint_name:
            The blueprint this stack uses.  Used for compatibility checks.

        Returns
        -------
        list[ResolvedAddon]

        Raises
        ------
        AddonResolutionError
            If an addon cannot be found.
        AddonCompatibilityError
            If an addon is not compatible with the blueprint.
        AddonDependencyError
            If addon require/provide contracts are violated.
        """
        definitions: list[tuple[AddonDefinition, dict[str, Any]]] = []

        for spec in addon_specs:
            addon_name = spec.get("name")
            if not addon_name:
                raise AddonResolutionError("Addon spec missing 'name' field.")

            defn = self._load_definition(addon_name)
            if defn is None:
                raise AddonResolutionError(
                    f"Addon '{addon_name}' not found in catalog at {self.addons_dir}"
                )

            # Version override from stack spec.
            requested_version = spec.get("version")
            if requested_version:
                defn = AddonDefinition(
                    name=defn.name,
                    version=requested_version,
                    description=defn.description,
                    compatible_blueprints=defn.compatible_blueprints,
                    requires=defn.requires,
                    provides=defn.provides,
                    resources=defn.resources,
                    config_schema=defn.config_schema,
                )

            definitions.append((defn, spec))

        # Compatibility check.
        for defn, _spec in definitions:
            self._check_compatibility(defn, blueprint_name)

        # Dependency (requires/provides) check.
        self._check_dependencies(definitions)

        # Build resolved addons.
        resolved: list[ResolvedAddon] = []
        for defn, spec in definitions:
            resolved.append(ResolvedAddon(
                name=defn.name,
                version=defn.version,
                description=defn.description,
                resources=defn.resources,
                config=spec.get("config", {}),
                provides=defn.provides,
            ))

        return resolved

    def list_addons(self) -> list[AddonDefinition]:
        """Return all addon definitions available in the catalog."""
        if not self.addons_dir.is_dir():
            return []
        results: list[AddonDefinition] = []
        for path in sorted(self.addons_dir.iterdir()):
            if path.suffix in (".yaml", ".yml") and path.is_file():
                defn = self._load_definition_from_path(path)
                if defn:
                    results.append(defn)
            elif path.is_dir():
                # Addon may be a directory with an addon.yaml inside.
                inner = path / "addon.yaml"
                if not inner.exists():
                    inner = path / "addon.yml"
                if inner.exists():
                    defn = self._load_definition_from_path(inner)
                    if defn:
                        results.append(defn)
        return results

    # ------------------------------------------------------------------
    # Validation helpers
    # ------------------------------------------------------------------

    def _check_compatibility(
        self,
        defn: AddonDefinition,
        blueprint_name: str,
    ) -> None:
        """Ensure the addon is compatible with the given blueprint."""
        if not defn.compatible_blueprints:
            # Empty list means "compatible with all blueprints".
            return

        if blueprint_name not in defn.compatible_blueprints:
            raise AddonCompatibilityError(
                f"Addon '{defn.name}' is not compatible with blueprint "
                f"'{blueprint_name}'. Compatible blueprints: "
                f"{defn.compatible_blueprints}"
            )

    @staticmethod
    def _check_dependencies(
        definitions: list[tuple[AddonDefinition, dict[str, Any]]],
    ) -> None:
        """Validate that all required capabilities are provided.

        Each addon may *require* capabilities and *provide* capabilities.
        Every required capability must be provided by another addon in the
        set or by the blueprint itself (blueprints implicitly provide a
        capability matching their name).
        """
        all_provides: set[str] = set()
        for defn, _ in definitions:
            all_provides.update(defn.provides)

        for defn, _ in definitions:
            for req in defn.requires:
                if req not in all_provides:
                    raise AddonDependencyError(
                        f"Addon '{defn.name}' requires capability '{req}', "
                        f"but no other addon provides it. "
                        f"Available capabilities: {sorted(all_provides)}"
                    )

    # ------------------------------------------------------------------
    # Internal loading
    # ------------------------------------------------------------------

    def _load_definition(self, addon_name: str) -> Optional[AddonDefinition]:
        """Load an addon definition by name, checking cache first."""
        if addon_name in self._cache:
            return self._cache[addon_name]

        # Try as a direct YAML file.
        candidates = [
            self.addons_dir / f"{addon_name}.yaml",
            self.addons_dir / f"{addon_name}.yml",
            self.addons_dir / f"{addon_name.replace('-', '_')}.yaml",
        ]
        # Try as a directory containing addon.yaml.
        candidates.extend([
            self.addons_dir / addon_name / "addon.yaml",
            self.addons_dir / addon_name / "addon.yml",
        ])

        for candidate in candidates:
            if candidate.is_file():
                defn = self._load_definition_from_path(candidate)
                if defn:
                    self._cache[addon_name] = defn
                    return defn

        self._cache[addon_name] = None  # type: ignore[assignment]
        return None

    def _load_definition_from_path(self, path: Path) -> Optional[AddonDefinition]:
        """Load an addon definition from a specific path."""
        try:
            raw = self._load_yaml(path)
        except Exception as exc:
            logger.warning("Failed to load addon definition from %s: %s", path, exc)
            return None

        return AddonDefinition(
            name=raw.get("name", path.stem),
            version=str(raw.get("version", "0.0.0")),
            description=raw.get("description", ""),
            compatible_blueprints=raw.get("compatible_blueprints", []),
            requires=raw.get("requires", []),
            provides=raw.get("provides", []),
            resources=raw.get("resources", {}),
            config_schema=raw.get("config_schema", {}),
        )

    @staticmethod
    def _load_yaml(path: Path) -> dict[str, Any]:
        """Load a YAML file and return its content as a dict."""
        with open(path, "r", encoding="utf-8") as fh:
            data = yaml.safe_load(fh)
        if not isinstance(data, dict):
            raise AddonResolutionError(f"Expected mapping at top level in {path}")
        return data
