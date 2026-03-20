"""
TerraForge Schema YAML Parser.

Loads, parses, and validates YAML schema files against a meta-schema.
Returns structured Python objects for use by the emitter and plugins.
"""

from __future__ import annotations

import copy
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Optional, Union

import yaml
import jsonschema


class SchemaValidationError(Exception):
    """Raised when a schema fails validation against the meta-schema."""
    pass


class SchemaLoadError(Exception):
    """Raised when a schema file cannot be loaded or parsed."""
    pass


# --- Meta-schema definition ---
# This JSON Schema defines the expected structure of TerraForge YAML schemas.
META_SCHEMA: dict[str, Any] = {
    "$schema": "http://json-schema.org/draft-07/schema#",
    "title": "TerraForge Module Schema",
    "type": "object",
    "required": ["apiVersion", "kind", "metadata", "spec"],
    "properties": {
        "apiVersion": {
            "type": "string",
            "enum": ["terrforge.io/v1alpha1", "terrforge.io/v1beta1", "terrforge.io/v1"],
        },
        "kind": {
            "type": "string",
            "enum": ["TerraformModule"],
        },
        "metadata": {
            "type": "object",
            "required": ["name"],
            "properties": {
                "name": {"type": "string", "pattern": "^[a-z][a-z0-9_-]*$"},
                "description": {"type": "string"},
                "version": {"type": "string"},
                "labels": {"type": "object", "additionalProperties": {"type": "string"}},
                "annotations": {"type": "object", "additionalProperties": {"type": "string"}},
            },
        },
        "spec": {
            "type": "object",
            "required": ["provider"],
            "properties": {
                "provider": {
                    "type": "object",
                    "required": ["name", "resource_type"],
                    "properties": {
                        "name": {"type": "string"},
                        "source": {"type": "string"},
                        "version": {"type": "string"},
                        "resource_type": {"type": "string"},
                    },
                },
                "terraform": {
                    "type": "object",
                    "properties": {
                        "required_version": {"type": "string"},
                    },
                },
                "inputs": {
                    "type": "object",
                    "properties": {
                        "required": {
                            "type": "array",
                            "items": {"$ref": "#/definitions/input_field"},
                        },
                        "optional": {
                            "type": "array",
                            "items": {"$ref": "#/definitions/input_field"},
                        },
                    },
                },
                "outputs": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "required": ["name", "value"],
                        "properties": {
                            "name": {"type": "string"},
                            "description": {"type": "string"},
                            "value": {"type": "string"},
                            "sensitive": {"type": "boolean"},
                        },
                    },
                },
                "features": {
                    "type": "object",
                    "additionalProperties": {
                        "type": "object",
                        "properties": {
                            "description": {"type": "string"},
                            "default": {"type": "boolean"},
                            "inputs": {
                                "type": "array",
                                "items": {"$ref": "#/definitions/input_field"},
                            },
                        },
                    },
                },
                "compliance": {
                    "type": "object",
                    "properties": {
                        "encryption": {
                            "type": "string",
                            "enum": ["required", "optional", "none"],
                        },
                        "logging": {
                            "type": "string",
                            "enum": ["required", "optional", "none"],
                        },
                        "public_access": {
                            "type": "string",
                            "enum": ["deny", "allow"],
                        },
                        "tags": {
                            "type": "array",
                            "items": {"type": "string"},
                        },
                    },
                },
                "dependencies": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "required": ["name"],
                        "properties": {
                            "name": {"type": "string"},
                            "type": {"type": "string"},
                            "attribute": {"type": "string"},
                        },
                    },
                },
                "lifecycle": {
                    "type": "object",
                    "properties": {
                        "prevent_destroy": {"type": "boolean"},
                        "create_before_destroy": {"type": "boolean"},
                        "ignore_changes": {
                            "type": "array",
                            "items": {"type": "string"},
                        },
                    },
                },
                "nested_blocks": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "required": ["name"],
                        "properties": {
                            "name": {"type": "string"},
                            "description": {"type": "string"},
                            "dynamic": {"type": "boolean"},
                            "for_each": {"type": "string"},
                            "condition": {"type": "string"},
                            "attributes": {
                                "type": "array",
                                "items": {"$ref": "#/definitions/input_field"},
                            },
                        },
                    },
                },
            },
        },
    },
    "definitions": {
        "input_field": {
            "type": "object",
            "required": ["name", "type"],
            "properties": {
                "name": {"type": "string"},
                "type": {"type": "string"},
                "description": {"type": "string"},
                "default": {},
                "sensitive": {"type": "boolean"},
                "validation": {
                    "type": "object",
                    "properties": {
                        "condition": {"type": "string"},
                        "error_message": {"type": "string"},
                        "regex": {"type": "string"},
                    },
                },
                "tf_argument": {"type": "string"},
            },
        },
    },
}


@dataclass
class InputField:
    """Represents a Terraform input variable."""
    name: str
    type: str
    description: str = ""
    default: Any = None
    sensitive: bool = False
    validation: Optional[dict[str, str]] = None
    tf_argument: Optional[str] = None

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> InputField:
        return cls(
            name=data["name"],
            type=data["type"],
            description=data.get("description", ""),
            default=data.get("default"),
            sensitive=data.get("sensitive", False),
            validation=data.get("validation"),
            tf_argument=data.get("tf_argument"),
        )


@dataclass
class OutputField:
    """Represents a Terraform output."""
    name: str
    value: str
    description: str = ""
    sensitive: bool = False

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> OutputField:
        return cls(
            name=data["name"],
            value=data["value"],
            description=data.get("description", ""),
            sensitive=data.get("sensitive", False),
        )


@dataclass
class NestedBlock:
    """Represents a nested block within a resource."""
    name: str
    description: str = ""
    dynamic: bool = False
    for_each: Optional[str] = None
    condition: Optional[str] = None
    attributes: list[InputField] = field(default_factory=list)

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> NestedBlock:
        return cls(
            name=data["name"],
            description=data.get("description", ""),
            dynamic=data.get("dynamic", False),
            for_each=data.get("for_each"),
            condition=data.get("condition"),
            attributes=[InputField.from_dict(a) for a in data.get("attributes", [])],
        )


@dataclass
class Feature:
    """Represents a toggleable feature of a module."""
    name: str
    description: str = ""
    default: bool = False
    inputs: list[InputField] = field(default_factory=list)

    @classmethod
    def from_dict(cls, name: str, data: dict[str, Any]) -> Feature:
        return cls(
            name=name,
            description=data.get("description", ""),
            default=data.get("default", False),
            inputs=[InputField.from_dict(i) for i in data.get("inputs", [])],
        )


@dataclass
class Dependency:
    """Represents a dependency on another schema/module."""
    name: str
    type: str = ""
    attribute: str = ""

    @classmethod
    def from_dict(cls, data: dict[str, Any]) -> Dependency:
        return cls(
            name=data["name"],
            type=data.get("type", ""),
            attribute=data.get("attribute", ""),
        )


@dataclass
class ParsedSchema:
    """Fully parsed and typed schema representation."""
    raw: dict[str, Any]
    api_version: str
    name: str
    description: str
    version: str
    labels: dict[str, str]
    provider_name: str
    provider_source: str
    provider_version: str
    resource_type: str
    terraform_version: str
    required_inputs: list[InputField]
    optional_inputs: list[InputField]
    outputs: list[OutputField]
    features: list[Feature]
    compliance: dict[str, Any]
    dependencies: list[Dependency]
    lifecycle: dict[str, Any]
    nested_blocks: list[NestedBlock]


class SchemaParser:
    """
    Parses and validates TerraForge YAML schema files.

    Loads YAML files, validates them against the meta-schema, and returns
    structured Python objects for consumption by the emitter and plugins.
    """

    def __init__(self, meta_schema: Optional[dict[str, Any]] = None):
        self._meta_schema = meta_schema or META_SCHEMA
        self._validator = jsonschema.Draft7Validator(self._meta_schema)
        self._loaded_schemas: dict[str, dict[str, Any]] = {}

    def load(self, path: Union[str, Path]) -> dict[str, Any]:
        """
        Load a YAML schema file and return its raw dict representation.

        Args:
            path: Path to the YAML schema file.

        Returns:
            Raw dictionary parsed from YAML.

        Raises:
            SchemaLoadError: If the file cannot be read or parsed.
        """
        path = Path(path)
        if not path.exists():
            raise SchemaLoadError(f"Schema file not found: {path}")

        try:
            with open(path, "r", encoding="utf-8") as f:
                data = yaml.safe_load(f)
        except yaml.YAMLError as exc:
            raise SchemaLoadError(f"Failed to parse YAML in {path}: {exc}")

        if not isinstance(data, dict):
            raise SchemaLoadError(f"Schema file {path} must contain a YAML mapping at the top level.")

        # Store by name for cross-reference resolution
        name = data.get("metadata", {}).get("name", path.stem)
        self._loaded_schemas[name] = data
        data["_source_path"] = str(path)

        return data

    def load_directory(self, directory: Union[str, Path]) -> list[dict[str, Any]]:
        """
        Load all YAML schema files from a directory.

        Args:
            directory: Path to directory containing schema files.

        Returns:
            List of raw schema dictionaries.
        """
        directory = Path(directory)
        if not directory.is_dir():
            raise SchemaLoadError(f"Not a directory: {directory}")

        schemas = []
        for ext in ("*.yaml", "*.yml"):
            for path in sorted(directory.glob(ext)):
                schemas.append(self.load(path))

        return schemas

    def validate(self, schema: dict[str, Any]) -> None:
        """
        Validate a schema against the meta-schema.

        Args:
            schema: Raw schema dictionary to validate.

        Raises:
            SchemaValidationError: If validation fails.
        """
        # Strip internal fields before validation
        schema_copy = {k: v for k, v in schema.items() if not k.startswith("_")}

        errors = list(self._validator.iter_errors(schema_copy))
        if errors:
            messages = []
            for error in errors:
                path = " -> ".join(str(p) for p in error.absolute_path) if error.absolute_path else "(root)"
                messages.append(f"  [{path}] {error.message}")
            raise SchemaValidationError(
                f"Schema validation failed with {len(errors)} error(s):\n" + "\n".join(messages)
            )

    def parse(self, schema: dict[str, Any]) -> ParsedSchema:
        """
        Parse a raw schema dict into a fully typed ParsedSchema object.

        Args:
            schema: Raw schema dictionary (as returned by load()).

        Returns:
            ParsedSchema with all fields populated.
        """
        metadata = schema.get("metadata", {})
        spec = schema.get("spec", {})
        provider = spec.get("provider", {})
        terraform = spec.get("terraform", {})
        inputs = spec.get("inputs", {})
        compliance = spec.get("compliance", {})
        lifecycle = spec.get("lifecycle", {})

        return ParsedSchema(
            raw=schema,
            api_version=schema.get("apiVersion", "terrforge.io/v1alpha1"),
            name=metadata.get("name", "unknown"),
            description=metadata.get("description", ""),
            version=metadata.get("version", "0.1.0"),
            labels=metadata.get("labels", {}),
            provider_name=provider.get("name", "aws"),
            provider_source=provider.get("source", "hashicorp/aws"),
            provider_version=provider.get("version", ">= 5.0"),
            resource_type=provider.get("resource_type", ""),
            terraform_version=terraform.get("required_version", ">= 1.5.0"),
            required_inputs=[InputField.from_dict(i) for i in inputs.get("required", [])],
            optional_inputs=[InputField.from_dict(i) for i in inputs.get("optional", [])],
            outputs=[OutputField.from_dict(o) for o in spec.get("outputs", [])],
            features=[Feature.from_dict(n, f) for n, f in spec.get("features", {}).items()],
            compliance=compliance,
            dependencies=[Dependency.from_dict(d) for d in spec.get("dependencies", [])],
            lifecycle=lifecycle,
            nested_blocks=[NestedBlock.from_dict(b) for b in spec.get("nested_blocks", [])],
        )

    def resolve_references(self, schema: dict[str, Any]) -> dict[str, Any]:
        """
        Resolve cross-references in a schema to other loaded schemas.

        Replaces dependency references with actual metadata from the
        referenced schemas (if loaded).

        Args:
            schema: Schema with potential cross-references.

        Returns:
            Schema with resolved references.
        """
        resolved = copy.deepcopy(schema)
        dependencies = resolved.get("spec", {}).get("dependencies", [])

        for dep in dependencies:
            dep_name = dep.get("name", "")
            if dep_name in self._loaded_schemas:
                ref_schema = self._loaded_schemas[dep_name]
                ref_meta = ref_schema.get("metadata", {})
                dep["_resolved"] = True
                dep["_ref_version"] = ref_meta.get("version", "")
                dep["_ref_resource_type"] = (
                    ref_schema.get("spec", {}).get("provider", {}).get("resource_type", "")
                )
            else:
                dep["_resolved"] = False

        return resolved

    def get_loaded_schema(self, name: str) -> Optional[dict[str, Any]]:
        """
        Get a previously loaded schema by name.

        Args:
            name: The metadata.name of the schema.

        Returns:
            The raw schema dict, or None if not loaded.
        """
        return self._loaded_schemas.get(name)

    @property
    def loaded_schemas(self) -> dict[str, dict[str, Any]]:
        """Return all loaded schemas keyed by name."""
        return dict(self._loaded_schemas)
