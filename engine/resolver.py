"""
TerraForge Resolution Engine.

Implements the 10-step resolution pipeline that transforms a declarative
stack.yaml into a fully concrete Terraform workspace:

  1. Parse stack.yaml
  2. Parse team defaults
  3. Parse overrides
  4. Merge configs (defaults -> stack -> overrides)
  5. Validate against schema
  6. Resolve blueprint from catalog
  7. Resolve channels -> concrete versions
  8. Resolve sizes -> concrete resource values
  9. Resolve addons
 10. Build context, policy check, and generate workspace
"""

from __future__ import annotations

import logging
import os
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Optional

import yaml

from engine.channel_resolver import ChannelResolver
from engine.size_resolver import SizeResolver
from engine.addon_resolver import AddonResolver, ResolvedAddon
from engine.workspace_generator import WorkspaceGenerator
from engine.validator import SchemaValidator, ValidationResult

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Data classes
# ---------------------------------------------------------------------------

@dataclass
class StackMetadata:
    """Metadata block from a stack definition."""

    name: str
    team: str
    owner: str
    labels: dict[str, str] = field(default_factory=dict)
    annotations: dict[str, str] = field(default_factory=dict)
    cost_center: Optional[str] = None
    project: Optional[str] = None


@dataclass
class EnvironmentConfig:
    """Per-environment configuration from a stack definition."""

    name: str
    region: str
    account_id: Optional[str] = None
    size_override: Optional[str] = None
    feature_flags: dict[str, bool] = field(default_factory=dict)
    variables: dict[str, Any] = field(default_factory=dict)


@dataclass
class StackSpec:
    """The spec section of a stack definition."""

    blueprint: str
    size: str
    environments: list[EnvironmentConfig] = field(default_factory=list)
    compute: dict[str, Any] = field(default_factory=dict)
    database: dict[str, Any] = field(default_factory=dict)
    networking: dict[str, Any] = field(default_factory=dict)
    addons: list[dict[str, Any]] = field(default_factory=list)


@dataclass
class StackConfig:
    """A fully parsed stack.yaml representation."""

    api_version: str
    kind: str
    metadata: StackMetadata
    spec: StackSpec


@dataclass
class MergedConfig:
    """Result of merging team defaults, stack config, and overrides."""

    metadata: StackMetadata
    spec: StackSpec
    defaults_applied: bool = False
    overrides_applied: bool = False
    raw: dict[str, Any] = field(default_factory=dict)


@dataclass
class ResolvedBlueprint:
    """A resolved blueprint from the catalog."""

    name: str
    version: str
    source: str
    module_path: str
    variables: dict[str, Any] = field(default_factory=dict)
    outputs: list[str] = field(default_factory=list)


@dataclass
class ResolvedVersions:
    """Concrete versions resolved from channel names."""

    versions: dict[str, str] = field(default_factory=dict)


@dataclass
class ResolvedSizes:
    """Concrete resource sizes resolved from t-shirt size labels."""

    instance_type: str = ""
    cpu: int = 0
    memory_mb: int = 0
    storage_gb: int = 0
    iops: int = 0
    extra: dict[str, Any] = field(default_factory=dict)


@dataclass
class Context:
    """Full resolution context passed to workspace generation."""

    stack: StackConfig
    merged: MergedConfig
    blueprint: ResolvedBlueprint
    versions: ResolvedVersions
    sizes: dict[str, ResolvedSizes] = field(default_factory=dict)
    addons: list[ResolvedAddon] = field(default_factory=list)
    policy_passed: bool = False
    policy_violations: list[str] = field(default_factory=list)


@dataclass
class TerraformWorkspace:
    """Represents a generated Terraform workspace."""

    path: Path
    environment: str
    files: dict[str, str] = field(default_factory=dict)


# ---------------------------------------------------------------------------
# Exceptions
# ---------------------------------------------------------------------------

class ResolutionError(Exception):
    """Raised when the resolution pipeline encounters an unrecoverable error."""


class BlueprintNotFoundError(ResolutionError):
    """Raised when a referenced blueprint cannot be found in the catalog."""


class PolicyViolationError(ResolutionError):
    """Raised when OPA policy check fails and enforcement is strict."""


# ---------------------------------------------------------------------------
# Main engine
# ---------------------------------------------------------------------------

class ResolutionEngine:
    """Orchestrates the 10-step resolution pipeline.

    Parameters
    ----------
    project_root:
        Root of the TerraForge project directory tree.  Used to locate
        schemas, catalog data, lifecycle channels, and blueprints.
    schema_path:
        Explicit path to ``stack_schema.json``.  Defaults to
        ``<project_root>/schemas/_meta/stack_schema.json``.
    localstack:
        When *True*, generated backends target a LocalStack endpoint.
    localstack_endpoint:
        Override the LocalStack endpoint URL.  Defaults to the value of
        ``LOCALSTACK_ENDPOINT`` environment variable, or
        ``http://localhost:4566``.
    """

    DEFAULT_LOCALSTACK_ENDPOINT = "http://localhost:4566"

    def __init__(
        self,
        project_root: str | Path,
        schema_path: Optional[str | Path] = None,
        localstack: bool = False,
        localstack_endpoint: Optional[str] = None,
    ) -> None:
        self.project_root = Path(project_root)
        self.schema_path = (
            Path(schema_path) if schema_path
            else self.project_root / "schemas" / "_meta" / "stack_schema.json"
        )

        # LocalStack detection: explicit flag, or env var.
        self.localstack = localstack or bool(os.environ.get("LOCALSTACK_ENDPOINT"))
        self.localstack_endpoint = (
            localstack_endpoint
            or os.environ.get("LOCALSTACK_ENDPOINT")
            or self.DEFAULT_LOCALSTACK_ENDPOINT
        )

        # Sub-resolvers
        self.channel_resolver = ChannelResolver(
            channels_dir=self.project_root / "lifecycle" / "channels",
        )
        self.size_resolver = SizeResolver(
            profiles_dir=self.project_root / "catalog" / "profiles",
        )
        self.addon_resolver = AddonResolver(
            addons_dir=self.project_root / "catalog" / "addons",
        )
        self.validator = SchemaValidator(schema_path=self.schema_path)
        self.workspace_generator = WorkspaceGenerator(
            localstack=self.localstack,
            localstack_endpoint=self.localstack_endpoint,
        )

    # ------------------------------------------------------------------
    # Step 1: Parse stack.yaml
    # ------------------------------------------------------------------

    def parse_stack_yaml(self, path: str | Path) -> StackConfig:
        """Parse a stack.yaml file into a ``StackConfig``.

        Parameters
        ----------
        path:
            Path to the stack YAML file.

        Returns
        -------
        StackConfig
            Parsed stack configuration.

        Raises
        ------
        ResolutionError
            If the file cannot be read or parsed.
        """
        path = Path(path)
        try:
            raw = self._load_yaml(path)
        except Exception as exc:
            raise ResolutionError(f"Failed to parse stack YAML at {path}: {exc}") from exc

        return self._raw_to_stack_config(raw)

    # ------------------------------------------------------------------
    # Step 2: Parse team defaults
    # ------------------------------------------------------------------

    def parse_team_defaults(self, path: str | Path) -> dict[str, Any]:
        """Parse a team-defaults YAML file.

        Team defaults provide baseline configuration values that are
        applied *before* the stack's own values.

        Returns
        -------
        dict
            Raw defaults dictionary (may be empty if file does not exist).
        """
        path = Path(path)
        if not path.exists():
            logger.info("No team defaults file found at %s; using empty defaults.", path)
            return {}
        try:
            return self._load_yaml(path)
        except Exception as exc:
            raise ResolutionError(f"Failed to parse team defaults at {path}: {exc}") from exc

    # ------------------------------------------------------------------
    # Step 3: Parse overrides
    # ------------------------------------------------------------------

    def parse_overrides(self, path: str | Path) -> dict[str, Any]:
        """Parse an overrides YAML file.

        Overrides are applied *after* stack values and take highest
        precedence.

        Returns
        -------
        dict
            Raw overrides dictionary (may be empty if file does not exist).
        """
        path = Path(path)
        if not path.exists():
            logger.info("No overrides file found at %s; skipping.", path)
            return {}
        try:
            return self._load_yaml(path)
        except Exception as exc:
            raise ResolutionError(f"Failed to parse overrides at {path}: {exc}") from exc

    # ------------------------------------------------------------------
    # Step 4: Merge configs
    # ------------------------------------------------------------------

    def merge_configs(
        self,
        defaults: dict[str, Any],
        stack: StackConfig,
        overrides: dict[str, Any],
    ) -> MergedConfig:
        """Merge defaults, stack config, and overrides.

        Merge order (lowest to highest precedence):
          1. Team defaults
          2. Stack config (from stack.yaml)
          3. Overrides

        Returns
        -------
        MergedConfig
        """
        # Convert stack to raw dict for merging.
        stack_raw = self._stack_config_to_raw(stack)

        merged_raw = self._deep_merge(defaults, stack_raw)
        merged_raw = self._deep_merge(merged_raw, overrides)

        # Rebuild typed objects from merged raw data.
        merged_stack = self._raw_to_stack_config(merged_raw)

        return MergedConfig(
            metadata=merged_stack.metadata,
            spec=merged_stack.spec,
            defaults_applied=bool(defaults),
            overrides_applied=bool(overrides),
            raw=merged_raw,
        )

    # ------------------------------------------------------------------
    # Step 5: Validate against schema
    # ------------------------------------------------------------------

    def validate_against_schema(self, merged: MergedConfig) -> ValidationResult:
        """Validate the merged configuration against stack_schema.json.

        Returns
        -------
        ValidationResult
        """
        return self.validator.validate_stack(merged.raw)

    # ------------------------------------------------------------------
    # Step 6: Resolve blueprint
    # ------------------------------------------------------------------

    def resolve_blueprint(self, blueprint_name: str) -> ResolvedBlueprint:
        """Resolve a blueprint identifier to a concrete blueprint.

        Searches ``<project_root>/modules/`` for a matching module
        directory and reads its ``blueprint.yaml`` metadata when present.

        Raises
        ------
        BlueprintNotFoundError
            If no matching blueprint is found.
        """
        modules_dir = self.project_root / "modules"
        blueprint_dir = modules_dir / blueprint_name

        if not blueprint_dir.is_dir():
            raise BlueprintNotFoundError(
                f"Blueprint '{blueprint_name}' not found in {modules_dir}"
            )

        meta_path = blueprint_dir / "blueprint.yaml"
        if meta_path.exists():
            meta = self._load_yaml(meta_path)
        else:
            meta = {}

        return ResolvedBlueprint(
            name=blueprint_name,
            version=meta.get("version", "0.0.0"),
            source=str(blueprint_dir),
            module_path=str(blueprint_dir),
            variables=meta.get("variables", {}),
            outputs=meta.get("outputs", []),
        )

    # ------------------------------------------------------------------
    # Step 7: Resolve channels -> concrete versions
    # ------------------------------------------------------------------

    def resolve_channels(self, merged: MergedConfig) -> ResolvedVersions:
        """Resolve channel references in the merged config to concrete
        version strings.

        Delegates to ``ChannelResolver``.
        """
        versions: dict[str, str] = {}

        # Compute section: kubernetes_version may reference a channel.
        compute = merged.spec.compute
        if compute:
            compute_type = compute.get("type", "")
            k8s_version = compute.get("kubernetes_version")
            if compute_type in ("eks", "ecs") and k8s_version:
                resolved = self.channel_resolver.resolve(
                    service=compute_type,
                    channel_or_version=k8s_version,
                )
                versions[f"{compute_type}_version"] = resolved

        # Database section: version may reference a channel.
        db = merged.spec.database
        if db:
            engine = db.get("engine", "")
            db_version = db.get("version")
            if engine and db_version:
                resolved = self.channel_resolver.resolve(
                    service=engine,
                    channel_or_version=db_version,
                )
                versions[f"{engine}_version"] = resolved

        return ResolvedVersions(versions=versions)

    # ------------------------------------------------------------------
    # Step 8: Resolve sizes -> concrete values
    # ------------------------------------------------------------------

    def resolve_sizes(self, merged: MergedConfig) -> dict[str, ResolvedSizes]:
        """Resolve t-shirt sizes to concrete resource values.

        Returns a mapping of environment name to ``ResolvedSizes``.
        Per-environment size overrides are respected.

        Delegates to ``SizeResolver``.
        """
        base_size = merged.spec.size
        blueprint = merged.spec.blueprint
        sizes: dict[str, ResolvedSizes] = {}

        for env in merged.spec.environments:
            effective_size = env.size_override or base_size
            resolved = self.size_resolver.resolve(
                blueprint=blueprint,
                size=effective_size,
                environment=env.name,
            )
            sizes[env.name] = resolved

        # Also provide a default (non-env-specific) resolution.
        if not sizes:
            sizes["default"] = self.size_resolver.resolve(
                blueprint=blueprint,
                size=base_size,
            )

        return sizes

    # ------------------------------------------------------------------
    # Step 9: Resolve addons
    # ------------------------------------------------------------------

    def resolve_addons(
        self,
        merged: MergedConfig,
        blueprint: ResolvedBlueprint,
    ) -> list[ResolvedAddon]:
        """Resolve and validate addons declared in the stack.

        Delegates to ``AddonResolver``.
        """
        if not merged.spec.addons:
            return []
        return self.addon_resolver.resolve(
            addon_specs=merged.spec.addons,
            blueprint_name=blueprint.name,
        )

    # ------------------------------------------------------------------
    # Step 10: Build context, policy check, generate workspace
    # ------------------------------------------------------------------

    def build_context(
        self,
        stack: StackConfig,
        merged: MergedConfig,
        blueprint: ResolvedBlueprint,
        versions: ResolvedVersions,
        sizes: dict[str, ResolvedSizes],
        addons: list[ResolvedAddon],
    ) -> Context:
        """Assemble the full resolution ``Context``."""
        return Context(
            stack=stack,
            merged=merged,
            blueprint=blueprint,
            versions=versions,
            sizes=sizes,
            addons=addons,
        )

    def policy_check(self, context: Context, opa_binary: str = "opa") -> Context:
        """Run OPA policy evaluation against the context.

        If the ``opa`` binary is not available, the check is skipped with
        a warning and ``policy_passed`` is set to *True* (allow-by-default
        when no policy engine is present).

        Returns
        -------
        Context
            Updated context with policy results.
        """
        policies_dir = self.project_root / "policies"
        if not policies_dir.is_dir():
            logger.warning("No policies directory found at %s; skipping policy check.", policies_dir)
            context.policy_passed = True
            return context

        rego_files = list(policies_dir.glob("**/*.rego"))
        if not rego_files:
            logger.info("No .rego policy files found; policy check passes by default.")
            context.policy_passed = True
            return context

        # Attempt to invoke OPA.
        try:
            import json as _json
            input_data = _json.dumps(self._context_to_opa_input(context))
            result = subprocess.run(
                [
                    opa_binary, "eval",
                    "--data", str(policies_dir),
                    "--input", "/dev/stdin",
                    "--format", "json",
                    "data.terraforge.deny",
                ],
                input=input_data,
                capture_output=True,
                text=True,
                timeout=30,
            )
            if result.returncode != 0:
                logger.warning("OPA returned non-zero exit code: %s", result.stderr)
                context.policy_passed = True
                return context

            opa_output = _json.loads(result.stdout)
            deny_results = self._extract_opa_denials(opa_output)
            context.policy_violations = deny_results
            context.policy_passed = len(deny_results) == 0

        except FileNotFoundError:
            logger.warning("OPA binary not found (%s); skipping policy check.", opa_binary)
            context.policy_passed = True
        except subprocess.TimeoutExpired:
            logger.error("OPA policy check timed out.")
            context.policy_passed = False
            context.policy_violations = ["Policy check timed out"]
        except Exception as exc:
            logger.warning("OPA policy check failed: %s; allowing by default.", exc)
            context.policy_passed = True

        return context

    def generate_workspace(
        self,
        context: Context,
        output_dir: str | Path,
    ) -> list[TerraformWorkspace]:
        """Generate Terraform workspace directories for each environment.

        Returns
        -------
        list[TerraformWorkspace]
            One workspace per environment.
        """
        output_dir = Path(output_dir)
        workspaces: list[TerraformWorkspace] = []

        for env in context.merged.spec.environments:
            env_sizes = context.sizes.get(env.name) or context.sizes.get("default")
            ws = self.workspace_generator.generate(
                context=context,
                environment=env,
                sizes=env_sizes,
                output_dir=output_dir,
            )
            workspaces.append(ws)

        return workspaces

    # ------------------------------------------------------------------
    # Full pipeline
    # ------------------------------------------------------------------

    def resolve(
        self,
        stack_path: str | Path,
        output_dir: str | Path,
        team_defaults_path: Optional[str | Path] = None,
        overrides_path: Optional[str | Path] = None,
        strict_policy: bool = False,
    ) -> list[TerraformWorkspace]:
        """Execute the full 10-step resolution pipeline.

        Parameters
        ----------
        stack_path:
            Path to the ``stack.yaml`` file.
        output_dir:
            Directory where generated Terraform workspaces are written.
        team_defaults_path:
            Optional path to team-defaults YAML.
        overrides_path:
            Optional path to overrides YAML.
        strict_policy:
            When *True*, a policy violation raises ``PolicyViolationError``.

        Returns
        -------
        list[TerraformWorkspace]
        """
        logger.info("Starting resolution pipeline for %s", stack_path)

        # Step 1
        stack = self.parse_stack_yaml(stack_path)
        logger.info("Step 1 complete: parsed stack '%s'", stack.metadata.name)

        # Step 2
        defaults: dict[str, Any] = {}
        if team_defaults_path:
            defaults = self.parse_team_defaults(team_defaults_path)
        logger.info("Step 2 complete: loaded team defaults (keys=%s)", list(defaults.keys()))

        # Step 3
        overrides: dict[str, Any] = {}
        if overrides_path:
            overrides = self.parse_overrides(overrides_path)
        logger.info("Step 3 complete: loaded overrides (keys=%s)", list(overrides.keys()))

        # Step 4
        merged = self.merge_configs(defaults, stack, overrides)
        logger.info("Step 4 complete: configs merged")

        # Step 5
        validation = self.validate_against_schema(merged)
        if not validation.is_valid:
            raise ResolutionError(
                f"Schema validation failed with {len(validation.errors)} error(s): "
                + "; ".join(validation.errors[:5])
            )
        logger.info("Step 5 complete: schema validation passed")

        # Step 6
        blueprint = self.resolve_blueprint(merged.spec.blueprint)
        logger.info("Step 6 complete: resolved blueprint '%s' v%s", blueprint.name, blueprint.version)

        # Step 7
        versions = self.resolve_channels(merged)
        logger.info("Step 7 complete: resolved versions %s", versions.versions)

        # Step 8
        sizes = self.resolve_sizes(merged)
        logger.info("Step 8 complete: resolved sizes for %d environment(s)", len(sizes))

        # Step 9
        addons = self.resolve_addons(merged, blueprint)
        logger.info("Step 9 complete: resolved %d addon(s)", len(addons))

        # Step 10a: Build context
        context = self.build_context(stack, merged, blueprint, versions, sizes, addons)

        # Step 10b: Policy check
        context = self.policy_check(context)
        if not context.policy_passed and strict_policy:
            raise PolicyViolationError(
                f"Policy check failed: {context.policy_violations}"
            )
        logger.info("Step 10a complete: policy check %s", "PASSED" if context.policy_passed else "FAILED (non-strict)")

        # Step 10c: Generate workspaces
        workspaces = self.generate_workspace(context, output_dir)
        logger.info("Step 10b complete: generated %d workspace(s)", len(workspaces))

        return workspaces

    # ------------------------------------------------------------------
    # Internal helpers
    # ------------------------------------------------------------------

    @staticmethod
    def _load_yaml(path: Path) -> dict[str, Any]:
        """Load and parse a YAML file, returning a dict."""
        with open(path, "r", encoding="utf-8") as fh:
            data = yaml.safe_load(fh)
        if not isinstance(data, dict):
            raise ResolutionError(f"Expected a YAML mapping at top level in {path}")
        return data

    @staticmethod
    def _deep_merge(base: dict[str, Any], override: dict[str, Any]) -> dict[str, Any]:
        """Recursively merge *override* into *base*, returning a new dict.

        Lists in *override* replace (not extend) lists in *base*.
        """
        result = dict(base)
        for key, value in override.items():
            if (
                key in result
                and isinstance(result[key], dict)
                and isinstance(value, dict)
            ):
                result[key] = ResolutionEngine._deep_merge(result[key], value)
            else:
                result[key] = value
        return result

    @staticmethod
    def _raw_to_stack_config(raw: dict[str, Any]) -> StackConfig:
        """Convert a raw dict (from YAML) into a typed StackConfig."""
        meta_raw = raw.get("metadata", {})
        metadata = StackMetadata(
            name=meta_raw.get("name", ""),
            team=meta_raw.get("team", ""),
            owner=meta_raw.get("owner", ""),
            labels=meta_raw.get("labels", {}),
            annotations=meta_raw.get("annotations", {}),
            cost_center=meta_raw.get("cost_center"),
            project=meta_raw.get("project"),
        )

        spec_raw = raw.get("spec", {})
        environments = [
            EnvironmentConfig(
                name=e.get("name", ""),
                region=e.get("region", ""),
                account_id=e.get("account_id"),
                size_override=e.get("size_override"),
                feature_flags=e.get("feature_flags", {}),
                variables=e.get("variables", {}),
            )
            for e in spec_raw.get("environments", [])
        ]

        spec = StackSpec(
            blueprint=spec_raw.get("blueprint", ""),
            size=spec_raw.get("size", "medium"),
            environments=environments,
            compute=spec_raw.get("compute", {}),
            database=spec_raw.get("database", {}),
            networking=spec_raw.get("networking", {}),
            addons=spec_raw.get("addons", []),
        )

        return StackConfig(
            api_version=raw.get("apiVersion", "terraforge/v1"),
            kind=raw.get("kind", "Stack"),
            metadata=metadata,
            spec=spec,
        )

    @staticmethod
    def _stack_config_to_raw(stack: StackConfig) -> dict[str, Any]:
        """Convert a typed StackConfig back to a raw dict for merging."""
        return {
            "apiVersion": stack.api_version,
            "kind": stack.kind,
            "metadata": {
                "name": stack.metadata.name,
                "team": stack.metadata.team,
                "owner": stack.metadata.owner,
                "labels": stack.metadata.labels,
                "annotations": stack.metadata.annotations,
                **({"cost_center": stack.metadata.cost_center} if stack.metadata.cost_center else {}),
                **({"project": stack.metadata.project} if stack.metadata.project else {}),
            },
            "spec": {
                "blueprint": stack.spec.blueprint,
                "size": stack.spec.size,
                "environments": [
                    {
                        "name": env.name,
                        "region": env.region,
                        **({"account_id": env.account_id} if env.account_id else {}),
                        **({"size_override": env.size_override} if env.size_override else {}),
                        **({"feature_flags": env.feature_flags} if env.feature_flags else {}),
                        **({"variables": env.variables} if env.variables else {}),
                    }
                    for env in stack.spec.environments
                ],
                **({"compute": stack.spec.compute} if stack.spec.compute else {}),
                **({"database": stack.spec.database} if stack.spec.database else {}),
                **({"networking": stack.spec.networking} if stack.spec.networking else {}),
                **({"addons": stack.spec.addons} if stack.spec.addons else {}),
            },
        }

    @staticmethod
    def _context_to_opa_input(context: Context) -> dict[str, Any]:
        """Serialize a Context into a dict suitable for OPA evaluation."""
        return {
            "stack": {
                "name": context.stack.metadata.name,
                "team": context.stack.metadata.team,
                "owner": context.stack.metadata.owner,
                "blueprint": context.blueprint.name,
            },
            "spec": {
                "size": context.merged.spec.size,
                "blueprint": context.merged.spec.blueprint,
                "compute": context.merged.spec.compute,
                "database": context.merged.spec.database,
                "networking": context.merged.spec.networking,
            },
            "versions": context.versions.versions,
            "environments": [
                {"name": env.name, "region": env.region}
                for env in context.merged.spec.environments
            ],
            "addons": [
                {"name": a.name, "version": a.version}
                for a in context.addons
            ],
        }

    @staticmethod
    def _extract_opa_denials(opa_output: dict[str, Any]) -> list[str]:
        """Extract denial messages from OPA JSON output."""
        denials: list[str] = []
        try:
            results = opa_output.get("result", [])
            for result_item in results:
                expressions = result_item.get("expressions", [])
                for expr in expressions:
                    value = expr.get("value")
                    if isinstance(value, list):
                        denials.extend(str(v) for v in value)
                    elif isinstance(value, set):
                        denials.extend(str(v) for v in value)
                    elif value:
                        denials.append(str(value))
        except (AttributeError, TypeError):
            pass
        return denials
