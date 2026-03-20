"""
TerraForge Schema Validator.

Validates stack configurations and overrides against JSON Schema definitions.
Uses the ``jsonschema`` library when available, with a fallback to basic
structural validation.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Optional

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------

@dataclass
class ValidationError:
    """A single validation error."""

    path: str
    message: str
    schema_path: str = ""

    def __str__(self) -> str:
        if self.path:
            return f"{self.path}: {self.message}"
        return self.message


@dataclass
class ValidationResult:
    """Aggregated result of a validation run."""

    is_valid: bool = True
    errors: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def add_error(self, error: str) -> None:
        """Add an error and mark the result as invalid."""
        self.errors.append(error)
        self.is_valid = False

    def add_warning(self, warning: str) -> None:
        """Add a non-fatal warning."""
        self.warnings.append(warning)


# ---------------------------------------------------------------------------
# Allowed override keys
# ---------------------------------------------------------------------------

ALLOWED_OVERRIDE_KEYS = {
    "spec": {
        "size",
        "compute",
        "database",
        "networking",
        "addons",
    },
    "metadata": {
        "labels",
        "annotations",
    },
}


# ---------------------------------------------------------------------------
# Validator
# ---------------------------------------------------------------------------

class SchemaValidator:
    """Validates stack YAML and override documents against JSON Schema.

    Parameters
    ----------
    schema_path:
        Path to the ``stack_schema.json`` file.
    """

    def __init__(self, schema_path: str | Path) -> None:
        self.schema_path = Path(schema_path)
        self._schema: Optional[dict[str, Any]] = None

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def validate_stack(self, data: dict[str, Any]) -> ValidationResult:
        """Validate a stack document against ``stack_schema.json``.

        Parameters
        ----------
        data:
            Raw stack dictionary (as loaded from YAML).

        Returns
        -------
        ValidationResult
        """
        schema = self._load_schema()
        if schema is None:
            result = ValidationResult()
            result.add_warning(
                f"Schema file not found at {self.schema_path}; "
                "validation skipped."
            )
            return result

        return self._validate_against_schema(data, schema)

    def validate_overrides(self, overrides: dict[str, Any]) -> ValidationResult:
        """Validate an overrides document against the allowed override schema.

        Only certain top-level and nested keys are permitted in overrides
        to prevent accidental full-stack redefinition.

        Parameters
        ----------
        overrides:
            Raw overrides dictionary.

        Returns
        -------
        ValidationResult
        """
        result = ValidationResult()

        if not isinstance(overrides, dict):
            result.add_error("Overrides must be a YAML mapping (dict).")
            return result

        for top_key, value in overrides.items():
            if top_key not in ALLOWED_OVERRIDE_KEYS:
                result.add_error(
                    f"Top-level key '{top_key}' is not allowed in overrides. "
                    f"Allowed: {sorted(ALLOWED_OVERRIDE_KEYS.keys())}"
                )
                continue

            if not isinstance(value, dict):
                continue

            allowed_subkeys = ALLOWED_OVERRIDE_KEYS[top_key]
            for sub_key in value:
                if sub_key not in allowed_subkeys:
                    result.add_error(
                        f"Key '{top_key}.{sub_key}' is not allowed in overrides. "
                        f"Allowed under '{top_key}': {sorted(allowed_subkeys)}"
                    )

        return result

    # ------------------------------------------------------------------
    # Internal
    # ------------------------------------------------------------------

    def _load_schema(self) -> Optional[dict[str, Any]]:
        """Load and cache the JSON schema."""
        if self._schema is not None:
            return self._schema

        if not self.schema_path.is_file():
            logger.warning("Schema file not found: %s", self.schema_path)
            return None

        try:
            with open(self.schema_path, "r", encoding="utf-8") as fh:
                self._schema = json.load(fh)
            return self._schema
        except Exception as exc:
            logger.error("Failed to load schema from %s: %s", self.schema_path, exc)
            return None

    def _validate_against_schema(
        self,
        data: dict[str, Any],
        schema: dict[str, Any],
    ) -> ValidationResult:
        """Run JSON Schema validation using ``jsonschema`` if available,
        otherwise fall back to structural checks."""
        result = ValidationResult()

        try:
            import jsonschema
            return self._validate_with_jsonschema(data, schema)
        except ImportError:
            logger.info(
                "jsonschema package not available; using built-in structural validation."
            )
            return self._validate_structural(data, schema)

    @staticmethod
    def _validate_with_jsonschema(
        data: dict[str, Any],
        schema: dict[str, Any],
    ) -> ValidationResult:
        """Validate using the ``jsonschema`` library."""
        import jsonschema

        result = ValidationResult()
        validator_cls = jsonschema.Draft202012Validator
        validator = validator_cls(schema)

        errors = sorted(validator.iter_errors(data), key=lambda e: list(e.absolute_path))
        for error in errors:
            path = ".".join(str(p) for p in error.absolute_path) or "(root)"
            result.add_error(f"{path}: {error.message}")

        return result

    @staticmethod
    def _validate_structural(
        data: dict[str, Any],
        schema: dict[str, Any],
    ) -> ValidationResult:
        """Basic structural validation when jsonschema is not installed.

        Checks:
        - Required top-level keys are present.
        - ``apiVersion`` and ``kind`` have expected values.
        - ``metadata`` contains required sub-keys.
        - ``spec`` contains required sub-keys.
        """
        result = ValidationResult()

        # Check required top-level keys.
        required = schema.get("required", [])
        for key in required:
            if key not in data:
                result.add_error(f"Missing required top-level key: '{key}'")

        # apiVersion check.
        api_props = schema.get("properties", {}).get("apiVersion", {})
        expected_api = api_props.get("const")
        if expected_api and data.get("apiVersion") != expected_api:
            result.add_error(
                f"apiVersion must be '{expected_api}', got '{data.get('apiVersion')}'"
            )

        # kind check.
        kind_props = schema.get("properties", {}).get("kind", {})
        expected_kind = kind_props.get("const")
        if expected_kind and data.get("kind") != expected_kind:
            result.add_error(
                f"kind must be '{expected_kind}', got '{data.get('kind')}'"
            )

        # metadata required keys.
        metadata_schema = schema.get("properties", {}).get("metadata", {})
        metadata_required = metadata_schema.get("required", [])
        metadata = data.get("metadata", {})
        if isinstance(metadata, dict):
            for key in metadata_required:
                if key not in metadata:
                    result.add_error(f"metadata: missing required key '{key}'")

        # spec required keys.
        spec_schema = schema.get("properties", {}).get("spec", {})
        spec_required = spec_schema.get("required", [])
        spec = data.get("spec", {})
        if isinstance(spec, dict):
            for key in spec_required:
                if key not in spec:
                    result.add_error(f"spec: missing required key '{key}'")

            # Validate size enum.
            size_schema = spec_schema.get("properties", {}).get("size", {})
            size_enum = size_schema.get("enum")
            if size_enum and spec.get("size") and spec["size"] not in size_enum:
                result.add_error(
                    f"spec.size: must be one of {size_enum}, got '{spec['size']}'"
                )

            # Validate environments is a non-empty list.
            envs = spec.get("environments")
            if envs is not None:
                if not isinstance(envs, list):
                    result.add_error("spec.environments: must be an array")
                elif len(envs) < 1:
                    result.add_error("spec.environments: must contain at least 1 item")
                else:
                    for i, env in enumerate(envs):
                        if not isinstance(env, dict):
                            result.add_error(f"spec.environments[{i}]: must be an object")
                            continue
                        if "name" not in env:
                            result.add_error(f"spec.environments[{i}]: missing 'name'")
                        if "region" not in env:
                            result.add_error(f"spec.environments[{i}]: missing 'region'")

        return result
