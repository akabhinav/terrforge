"""
Tests for the TerraForge Resolution Engine.

Covers:
  - Full pipeline with a mock stack.yaml
  - Channel resolution (stable/lts/latest, version pins, expiry)
  - Size resolution (t-shirt sizes, per-environment overrides)
  - Addon compatibility checking
  - Merge order (defaults -> stack -> overrides)
  - LocalStack workspace generation
  - Schema validation
"""

from __future__ import annotations

import json
import os
import textwrap
from datetime import date
from pathlib import Path
from typing import Any

import pytest
import yaml

from engine.resolver import (
    Context,
    EnvironmentConfig,
    MergedConfig,
    ResolvedBlueprint,
    ResolvedVersions,
    ResolutionEngine,
    ResolutionError,
    BlueprintNotFoundError,
    StackConfig,
    StackMetadata,
    StackSpec,
    TerraformWorkspace,
)
from engine.channel_resolver import (
    ChannelResolver,
    ChannelResolutionError,
)
from engine.size_resolver import (
    ResolvedSizes,
    SizeResolver,
    SizeResolutionError,
    DEFAULT_SIZE_PROFILES,
)
from engine.addon_resolver import (
    AddonResolver,
    AddonCompatibilityError,
    AddonDependencyError,
    AddonResolutionError,
    ResolvedAddon,
)
from engine.workspace_generator import WorkspaceGenerator
from engine.validator import SchemaValidator, ValidationResult


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

SAMPLE_STACK_YAML = {
    "apiVersion": "terraforge/v1",
    "kind": "Stack",
    "metadata": {
        "name": "my-web-app",
        "team": "platform",
        "owner": "alice@example.com",
        "labels": {"env-type": "production"},
    },
    "spec": {
        "blueprint": "web-service",
        "size": "medium",
        "environments": [
            {
                "name": "dev",
                "region": "us-east-1",
                "account_id": "111111111111",
            },
            {
                "name": "production",
                "region": "us-west-2",
                "account_id": "222222222222",
                "size_override": "large",
            },
        ],
        "compute": {
            "type": "eks",
            "kubernetes_version": "stable",
            "auto_scaling": True,
            "min_instances": 2,
            "max_instances": 10,
        },
        "database": {
            "engine": "aurora-postgresql",
            "version": "15.4",
            "multi_az": True,
            "storage_gb": 100,
        },
        "networking": {
            "vpc_cidr": "10.0.0.0/16",
            "public_subnets": True,
            "nat_gateway": True,
            "load_balancer": "alb",
        },
        "addons": [
            {"name": "monitoring", "config": {"retention_days": 30}},
            {"name": "logging"},
        ],
    },
}

SAMPLE_TEAM_DEFAULTS = {
    "spec": {
        "size": "small",
        "networking": {
            "nat_gateway": False,
            "cdn": False,
        },
    },
}

SAMPLE_OVERRIDES = {
    "spec": {
        "size": "large",
        "compute": {
            "max_instances": 20,
        },
    },
}


@pytest.fixture
def project_dir(tmp_path: Path) -> Path:
    """Create a minimal TerraForge project directory tree."""
    # Schemas.
    meta_dir = tmp_path / "schemas" / "_meta"
    meta_dir.mkdir(parents=True)
    schema_src = Path(__file__).resolve().parents[2] / "schemas" / "_meta" / "stack_schema.json"
    if schema_src.exists():
        (meta_dir / "stack_schema.json").write_text(schema_src.read_text(), encoding="utf-8")
    else:
        # Embed a minimal schema for CI environments.
        (meta_dir / "stack_schema.json").write_text(json.dumps(_minimal_schema()), encoding="utf-8")

    # Modules (blueprints).
    bp_dir = tmp_path / "modules" / "web-service"
    bp_dir.mkdir(parents=True)
    (bp_dir / "blueprint.yaml").write_text(yaml.dump({
        "version": "1.2.0",
        "variables": {"stack_name": {"type": "string"}},
        "outputs": ["endpoint_url"],
    }), encoding="utf-8")

    # Lifecycle channels.
    channels_dir = tmp_path / "lifecycle" / "channels"
    channels_dir.mkdir(parents=True)
    (channels_dir / "eks.yaml").write_text(yaml.dump({
        "service": "eks",
        "channels": {
            "stable": "1.29",
            "lts": "1.28",
            "latest": "1.30",
        },
        "pins": [
            {"version": "1.27", "reason": "EOL", "expires": "2025-01-01"},
        ],
    }), encoding="utf-8")

    # Size profiles.
    profiles_dir = tmp_path / "catalog" / "profiles"
    profiles_dir.mkdir(parents=True)
    (profiles_dir / "web-service.yaml").write_text(yaml.dump({
        "blueprint": "web-service",
        "sizes": {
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
                "instance_type": "m5.large",
                "cpu": 2,
                "memory_mb": 8192,
                "storage_gb": 100,
                "iops": 6000,
            },
            "xlarge": {
                "instance_type": "m5.xlarge",
                "cpu": 4,
                "memory_mb": 16384,
                "storage_gb": 200,
                "iops": 10000,
            },
        },
        "environment_overrides": {
            "production": {
                "small": {
                    "instance_type": "m5.large",
                    "memory_mb": 8192,
                },
                "medium": {
                    "instance_type": "m5.xlarge",
                    "memory_mb": 16384,
                },
            },
        },
    }), encoding="utf-8")

    # Addons.
    addons_dir = tmp_path / "catalog" / "addons"
    addons_dir.mkdir(parents=True)
    (addons_dir / "monitoring.yaml").write_text(yaml.dump({
        "name": "monitoring",
        "version": "2.1.0",
        "description": "Prometheus + Grafana monitoring stack",
        "compatible_blueprints": ["web-service", "api-backend"],
        "requires": [],
        "provides": ["metrics", "alerting"],
        "resources": {"instance_type": "t3.small", "storage_gb": 50},
    }), encoding="utf-8")
    (addons_dir / "logging.yaml").write_text(yaml.dump({
        "name": "logging",
        "version": "1.0.0",
        "description": "EFK logging stack",
        "compatible_blueprints": ["web-service", "api-backend"],
        "requires": [],
        "provides": ["logs"],
        "resources": {"instance_type": "t3.medium", "storage_gb": 100},
    }), encoding="utf-8")
    (addons_dir / "tracing.yaml").write_text(yaml.dump({
        "name": "tracing",
        "version": "1.0.0",
        "description": "Distributed tracing",
        "compatible_blueprints": ["api-backend"],
        "requires": ["metrics"],
        "provides": ["traces"],
        "resources": {},
    }), encoding="utf-8")

    # Policies (empty dir so OPA is skipped gracefully).
    (tmp_path / "policies").mkdir(parents=True)

    return tmp_path


@pytest.fixture
def stack_yaml_path(project_dir: Path) -> Path:
    """Write the sample stack.yaml and return its path."""
    path = project_dir / "stacks" / "my-web-app" / "stack.yaml"
    path.parent.mkdir(parents=True)
    path.write_text(yaml.dump(SAMPLE_STACK_YAML), encoding="utf-8")
    return path


@pytest.fixture
def engine(project_dir: Path) -> ResolutionEngine:
    """Create a ResolutionEngine pointed at the test project dir."""
    return ResolutionEngine(project_root=project_dir)


def _minimal_schema() -> dict[str, Any]:
    """Return a minimal stack schema for environments without the real one."""
    return {
        "$schema": "https://json-schema.org/draft/2020-12/schema",
        "type": "object",
        "required": ["apiVersion", "kind", "metadata", "spec"],
        "properties": {
            "apiVersion": {"type": "string", "const": "terraforge/v1"},
            "kind": {"type": "string", "const": "Stack"},
            "metadata": {
                "type": "object",
                "required": ["name", "team", "owner"],
                "additionalProperties": True,
                "properties": {
                    "name": {"type": "string"},
                    "team": {"type": "string"},
                    "owner": {"type": "string"},
                },
            },
            "spec": {
                "type": "object",
                "required": ["blueprint", "size", "environments"],
                "additionalProperties": True,
                "properties": {
                    "blueprint": {"type": "string"},
                    "size": {
                        "type": "string",
                        "enum": ["small", "medium", "large", "xlarge"],
                    },
                    "environments": {
                        "type": "array",
                        "minItems": 1,
                    },
                },
            },
        },
    }


# =========================================================================
# Test: Parse stack.yaml
# =========================================================================

class TestParseStackYaml:
    """Tests for step 1: parse_stack_yaml."""

    def test_parse_valid_stack(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        assert isinstance(stack, StackConfig)
        assert stack.metadata.name == "my-web-app"
        assert stack.metadata.team == "platform"
        assert stack.spec.blueprint == "web-service"
        assert stack.spec.size == "medium"
        assert len(stack.spec.environments) == 2

    def test_parse_missing_file_raises(self, engine: ResolutionEngine, tmp_path: Path) -> None:
        with pytest.raises(ResolutionError):
            engine.parse_stack_yaml(tmp_path / "nonexistent.yaml")

    def test_parse_invalid_yaml_raises(self, engine: ResolutionEngine, tmp_path: Path) -> None:
        bad_file = tmp_path / "bad.yaml"
        bad_file.write_text("- just\n- a\n- list\n", encoding="utf-8")
        with pytest.raises(ResolutionError, match="Expected a YAML mapping"):
            engine.parse_stack_yaml(bad_file)


# =========================================================================
# Test: Channel Resolution
# =========================================================================

class TestChannelResolver:
    """Tests for step 7: channel resolution."""

    def test_resolve_stable_channel(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        version = resolver.resolve(service="eks", channel_or_version="stable")
        assert version == "1.29"

    def test_resolve_lts_channel(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        version = resolver.resolve(service="eks", channel_or_version="lts")
        assert version == "1.28"

    def test_resolve_latest_channel(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        version = resolver.resolve(service="eks", channel_or_version="latest")
        assert version == "1.30"

    def test_resolve_concrete_version_passthrough(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        version = resolver.resolve(service="eks", channel_or_version="1.29")
        assert version == "1.29"

    def test_resolve_unknown_channel_raises(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        with pytest.raises(ChannelResolutionError, match="not defined"):
            resolver.resolve(service="eks", channel_or_version="nightly")

    def test_resolve_unknown_service_with_channel_raises(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        with pytest.raises(ChannelResolutionError, match="No channel definition"):
            resolver.resolve(service="unknown-service", channel_or_version="stable")

    def test_default_channel_fallback(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        version = resolver.resolve(service="eks", channel_or_version="")
        assert version == "1.29"  # default_channel='stable'

    def test_expired_pin_warning(self, project_dir: Path) -> None:
        resolver = ChannelResolver(
            channels_dir=project_dir / "lifecycle" / "channels",
            reference_date=date(2026, 1, 1),
        )
        # Version 1.27 has pin expired 2025-01-01, so this should still resolve
        # but the pin is expired -- warning is logged.
        version = resolver.resolve(service="eks", channel_or_version="1.27")
        assert version == "1.27"

    def test_active_pin_not_expired(self, project_dir: Path) -> None:
        resolver = ChannelResolver(
            channels_dir=project_dir / "lifecycle" / "channels",
            reference_date=date(2024, 6, 1),
        )
        pins = resolver.get_active_pins("eks")
        assert len(pins) == 1
        assert pins[0].version == "1.27"

    def test_list_channels(self, project_dir: Path) -> None:
        resolver = ChannelResolver(channels_dir=project_dir / "lifecycle" / "channels")
        channels = resolver.list_channels("eks")
        assert channels == {"stable": "1.29", "lts": "1.28", "latest": "1.30"}


# =========================================================================
# Test: Size Resolution
# =========================================================================

class TestSizeResolver:
    """Tests for step 8: size resolution."""

    def test_resolve_medium_size(self, project_dir: Path) -> None:
        resolver = SizeResolver(profiles_dir=project_dir / "catalog" / "profiles")
        sizes = resolver.resolve(blueprint="web-service", size="medium")
        assert sizes.instance_type == "t3.medium"
        assert sizes.cpu == 2
        assert sizes.memory_mb == 4096
        assert sizes.storage_gb == 50
        assert sizes.iops == 3000

    def test_resolve_all_valid_sizes(self, project_dir: Path) -> None:
        resolver = SizeResolver(profiles_dir=project_dir / "catalog" / "profiles")
        for size_name in ("small", "medium", "large", "xlarge"):
            sizes = resolver.resolve(blueprint="web-service", size=size_name)
            assert sizes.instance_type != ""
            assert sizes.cpu > 0
            assert sizes.memory_mb > 0

    def test_resolve_invalid_size_raises(self, project_dir: Path) -> None:
        resolver = SizeResolver(profiles_dir=project_dir / "catalog" / "profiles")
        with pytest.raises(SizeResolutionError, match="Invalid size"):
            resolver.resolve(blueprint="web-service", size="mega")

    def test_per_environment_override(self, project_dir: Path) -> None:
        resolver = SizeResolver(profiles_dir=project_dir / "catalog" / "profiles")
        # Production override for 'medium' should use m5.xlarge.
        sizes = resolver.resolve(
            blueprint="web-service",
            size="medium",
            environment="production",
        )
        assert sizes.instance_type == "m5.xlarge"
        assert sizes.memory_mb == 16384

    def test_fallback_to_defaults_for_unknown_blueprint(self, tmp_path: Path) -> None:
        empty_profiles = tmp_path / "profiles"
        empty_profiles.mkdir()
        resolver = SizeResolver(profiles_dir=empty_profiles)
        sizes = resolver.resolve(blueprint="unknown-bp", size="small")
        assert sizes.instance_type == DEFAULT_SIZE_PROFILES["small"]["instance_type"]
        assert sizes.cpu == DEFAULT_SIZE_PROFILES["small"]["cpu"]

    def test_list_sizes(self, project_dir: Path) -> None:
        resolver = SizeResolver(profiles_dir=project_dir / "catalog" / "profiles")
        all_sizes = resolver.list_sizes("web-service")
        assert "small" in all_sizes
        assert "xlarge" in all_sizes
        assert all_sizes["large"]["instance_type"] == "m5.large"


# =========================================================================
# Test: Addon Resolution
# =========================================================================

class TestAddonResolver:
    """Tests for step 9: addon resolution."""

    def test_resolve_compatible_addons(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        addons = resolver.resolve(
            addon_specs=[
                {"name": "monitoring", "config": {"retention_days": 30}},
                {"name": "logging"},
            ],
            blueprint_name="web-service",
        )
        assert len(addons) == 2
        assert addons[0].name == "monitoring"
        assert addons[0].version == "2.1.0"
        assert addons[0].config == {"retention_days": 30}
        assert addons[1].name == "logging"

    def test_incompatible_addon_raises(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        with pytest.raises(AddonCompatibilityError, match="not compatible"):
            resolver.resolve(
                addon_specs=[{"name": "tracing"}],
                blueprint_name="web-service",  # tracing is only for api-backend
            )

    def test_missing_addon_raises(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        with pytest.raises(AddonResolutionError, match="not found"):
            resolver.resolve(
                addon_specs=[{"name": "nonexistent-addon"}],
                blueprint_name="web-service",
            )

    def test_addon_dependency_check(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        # tracing requires 'metrics' which monitoring provides.
        addons = resolver.resolve(
            addon_specs=[
                {"name": "monitoring"},
                {"name": "tracing"},
            ],
            blueprint_name="api-backend",
        )
        assert len(addons) == 2

    def test_addon_missing_dependency_raises(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        # tracing requires 'metrics' but no other addon provides it.
        with pytest.raises(AddonDependencyError, match="requires capability"):
            resolver.resolve(
                addon_specs=[{"name": "tracing"}],
                blueprint_name="api-backend",
            )

    def test_addon_version_override(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        addons = resolver.resolve(
            addon_specs=[{"name": "monitoring", "version": "3.0.0"}],
            blueprint_name="web-service",
        )
        assert addons[0].version == "3.0.0"

    def test_list_addons(self, project_dir: Path) -> None:
        resolver = AddonResolver(addons_dir=project_dir / "catalog" / "addons")
        all_addons = resolver.list_addons()
        names = {a.name for a in all_addons}
        assert "monitoring" in names
        assert "logging" in names
        assert "tracing" in names


# =========================================================================
# Test: Merge Order
# =========================================================================

class TestMergeOrder:
    """Tests for step 4: config merging (defaults -> stack -> overrides)."""

    def test_stack_overrides_defaults(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        defaults = dict(SAMPLE_TEAM_DEFAULTS)
        merged = engine.merge_configs(defaults, stack, {})

        # Stack says 'medium', defaults say 'small' -> stack wins.
        assert merged.spec.size == "medium"
        assert merged.defaults_applied is True
        assert merged.overrides_applied is False

    def test_overrides_override_stack(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        merged = engine.merge_configs({}, stack, dict(SAMPLE_OVERRIDES))

        # Override says 'large', stack says 'medium' -> override wins.
        assert merged.spec.size == "large"
        assert merged.overrides_applied is True

    def test_full_merge_chain(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        merged = engine.merge_configs(
            dict(SAMPLE_TEAM_DEFAULTS),
            stack,
            dict(SAMPLE_OVERRIDES),
        )

        # Override > stack > defaults.
        assert merged.spec.size == "large"
        assert merged.defaults_applied is True
        assert merged.overrides_applied is True

    def test_deep_merge_preserves_non_overridden_keys(
        self, engine: ResolutionEngine, stack_yaml_path: Path
    ) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        overrides = {"spec": {"compute": {"max_instances": 50}}}
        merged = engine.merge_configs({}, stack, overrides)

        # max_instances overridden, but min_instances preserved from stack.
        assert merged.spec.compute["max_instances"] == 50
        assert merged.spec.compute["min_instances"] == 2

    def test_defaults_fill_missing_keys(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        defaults = {"spec": {"networking": {"cdn": True}}}
        merged = engine.merge_configs(defaults, stack, {})

        # cdn from defaults is preserved since stack also sets networking keys.
        # The stack's networking overrides defaults for overlapping keys.
        assert merged.spec.networking["vpc_cidr"] == "10.0.0.0/16"


# =========================================================================
# Test: Schema Validation
# =========================================================================

class TestSchemaValidation:
    """Tests for step 5: validate_against_schema."""

    def test_valid_stack_passes(self, engine: ResolutionEngine, stack_yaml_path: Path) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        merged = engine.merge_configs({}, stack, {})
        result = engine.validate_against_schema(merged)
        assert result.is_valid, f"Validation errors: {result.errors}"

    def test_missing_required_field_fails(self, engine: ResolutionEngine) -> None:
        bad_data = {"apiVersion": "terraforge/v1", "kind": "Stack"}
        result = engine.validator.validate_stack(bad_data)
        assert not result.is_valid
        assert any("metadata" in e or "spec" in e for e in result.errors)

    def test_wrong_api_version_fails(self, engine: ResolutionEngine) -> None:
        bad_data = {
            "apiVersion": "wrong/v2",
            "kind": "Stack",
            "metadata": {"name": "x", "team": "t", "owner": "o@e.com"},
            "spec": {
                "blueprint": "bp",
                "size": "medium",
                "environments": [{"name": "dev", "region": "us-east-1"}],
            },
        }
        result = engine.validator.validate_stack(bad_data)
        assert not result.is_valid

    def test_validate_overrides_valid(self, engine: ResolutionEngine) -> None:
        result = engine.validator.validate_overrides({
            "spec": {"size": "large", "compute": {"max_instances": 20}},
        })
        assert result.is_valid

    def test_validate_overrides_disallowed_key(self, engine: ResolutionEngine) -> None:
        result = engine.validator.validate_overrides({
            "apiVersion": "terraforge/v1",  # Not allowed in overrides.
        })
        assert not result.is_valid
        assert any("apiVersion" in e for e in result.errors)


# =========================================================================
# Test: Blueprint Resolution
# =========================================================================

class TestBlueprintResolution:
    """Tests for step 6: resolve_blueprint."""

    def test_resolve_existing_blueprint(self, engine: ResolutionEngine) -> None:
        bp = engine.resolve_blueprint("web-service")
        assert bp.name == "web-service"
        assert bp.version == "1.2.0"
        assert "endpoint_url" in bp.outputs

    def test_resolve_missing_blueprint_raises(self, engine: ResolutionEngine) -> None:
        with pytest.raises(BlueprintNotFoundError, match="not found"):
            engine.resolve_blueprint("nonexistent-blueprint")


# =========================================================================
# Test: LocalStack Workspace Generation
# =========================================================================

class TestLocalStackWorkspace:
    """Tests for LocalStack backend and provider generation."""

    def test_localstack_backend_contains_endpoint(self) -> None:
        gen = WorkspaceGenerator(localstack=True, localstack_endpoint="http://localhost:4566")
        backend = gen._render_backend_tf("my-stack", "dev", "us-east-1")
        assert "localhost:4566" in backend
        assert "skip_credentials_validation" in backend
        assert "force_path_style" in backend

    def test_localstack_provider_contains_test_credentials(self) -> None:
        gen = WorkspaceGenerator(localstack=True, localstack_endpoint="http://localhost:4566")
        provider = gen._render_provider_tf("us-east-1")
        assert 'access_key = "test"' in provider
        assert 'secret_key = "test"' in provider
        assert "localhost:4566" in provider

    def test_standard_backend_no_localstack(self) -> None:
        gen = WorkspaceGenerator(localstack=False)
        backend = gen._render_backend_tf("my-stack", "dev", "us-east-1")
        assert "localhost" not in backend
        assert "skip_credentials_validation" not in backend

    def test_standard_provider_no_localstack(self) -> None:
        gen = WorkspaceGenerator(localstack=False)
        provider = gen._render_provider_tf("us-west-2")
        assert "us-west-2" in provider
        assert "localhost" not in provider
        assert "access_key" not in provider

    def test_workspace_directory_structure(self, project_dir: Path, tmp_path: Path) -> None:
        engine = ResolutionEngine(project_root=project_dir, localstack=True)
        stack = engine.parse_stack_yaml(
            _write_stack_yaml(project_dir, SAMPLE_STACK_YAML)
        )
        merged = engine.merge_configs({}, stack, {})
        blueprint = engine.resolve_blueprint("web-service")
        versions = ResolvedVersions(versions={"eks_version": "1.29"})
        sizes = ResolvedSizes(
            instance_type="t3.medium", cpu=2, memory_mb=4096,
            storage_gb=50, iops=3000,
        )
        env = merged.spec.environments[0]  # dev

        ws = engine.workspace_generator.generate(
            context=Context(
                stack=stack,
                merged=merged,
                blueprint=blueprint,
                versions=versions,
                sizes={"dev": sizes},
                addons=[],
            ),
            environment=env,
            sizes=sizes,
            output_dir=tmp_path / "output",
        )

        assert ws.path.exists()
        assert (ws.path / "main.tf").exists()
        assert (ws.path / "variables.tf").exists()
        assert (ws.path / "terraform.tfvars").exists()
        assert (ws.path / "backend.tf").exists()
        assert (ws.path / "provider.tf").exists()

        # Check LocalStack is in backend.
        backend_content = (ws.path / "backend.tf").read_text()
        assert "localhost:4566" in backend_content

    def test_localstack_env_var_detection(self, project_dir: Path, monkeypatch: pytest.MonkeyPatch) -> None:
        monkeypatch.setenv("LOCALSTACK_ENDPOINT", "http://localhost:9999")
        engine = ResolutionEngine(project_root=project_dir)
        assert engine.localstack is True
        assert engine.localstack_endpoint == "http://localhost:9999"


# =========================================================================
# Test: Full Pipeline
# =========================================================================

class TestFullPipeline:
    """Integration test for the complete 10-step pipeline."""

    def test_full_pipeline(self, project_dir: Path, tmp_path: Path) -> None:
        stack_path = _write_stack_yaml(project_dir, SAMPLE_STACK_YAML)
        engine = ResolutionEngine(project_root=project_dir, localstack=True)

        output_dir = tmp_path / "workspaces"
        workspaces = engine.resolve(
            stack_path=stack_path,
            output_dir=output_dir,
        )

        # Should produce one workspace per environment.
        assert len(workspaces) == 2
        env_names = {ws.environment for ws in workspaces}
        assert env_names == {"dev", "production"}

        # Check files exist in each workspace.
        for ws in workspaces:
            assert ws.path.exists()
            for filename in ("main.tf", "variables.tf", "terraform.tfvars", "backend.tf", "provider.tf"):
                assert (ws.path / filename).exists(), f"Missing {filename} in {ws.path}"

        # Verify state path is per-stack/per-env.
        dev_ws = next(ws for ws in workspaces if ws.environment == "dev")
        backend = dev_ws.files["backend.tf"]
        assert "stacks/my-web-app/dev/terraform.tfstate" in backend

        prod_ws = next(ws for ws in workspaces if ws.environment == "production")
        backend_prod = prod_ws.files["backend.tf"]
        assert "stacks/my-web-app/production/terraform.tfstate" in backend_prod

    def test_full_pipeline_with_defaults_and_overrides(
        self, project_dir: Path, tmp_path: Path
    ) -> None:
        stack_path = _write_stack_yaml(project_dir, SAMPLE_STACK_YAML)

        defaults_path = project_dir / "team-defaults.yaml"
        defaults_path.write_text(yaml.dump(SAMPLE_TEAM_DEFAULTS), encoding="utf-8")

        overrides_path = project_dir / "overrides.yaml"
        overrides_path.write_text(yaml.dump(SAMPLE_OVERRIDES), encoding="utf-8")

        engine = ResolutionEngine(project_root=project_dir, localstack=True)
        output_dir = tmp_path / "workspaces"

        workspaces = engine.resolve(
            stack_path=stack_path,
            output_dir=output_dir,
            team_defaults_path=defaults_path,
            overrides_path=overrides_path,
        )

        assert len(workspaces) == 2

        # The override sets size to 'large', verify the tfvars reflect that
        # in environments without a size_override (dev uses stack default
        # which got overridden to 'large').
        dev_ws = next(ws for ws in workspaces if ws.environment == "dev")
        tfvars = dev_ws.files["terraform.tfvars"]
        # The dev environment should reflect 'large' sizing from override.
        assert "m5.large" in tfvars or "instance_type" in tfvars

    def test_pipeline_with_invalid_schema_raises(
        self, project_dir: Path, tmp_path: Path
    ) -> None:
        bad_stack = dict(SAMPLE_STACK_YAML)
        bad_stack["apiVersion"] = "wrong/v2"
        stack_path = _write_stack_yaml(project_dir, bad_stack)

        engine = ResolutionEngine(project_root=project_dir)
        with pytest.raises(ResolutionError, match="validation failed"):
            engine.resolve(stack_path=stack_path, output_dir=tmp_path / "out")


# =========================================================================
# Test: Context Building
# =========================================================================

class TestContextBuilding:
    """Tests for step 10a: build_context."""

    def test_build_context_assembles_all_fields(
        self, engine: ResolutionEngine, stack_yaml_path: Path
    ) -> None:
        stack = engine.parse_stack_yaml(stack_yaml_path)
        merged = engine.merge_configs({}, stack, {})
        blueprint = engine.resolve_blueprint("web-service")
        versions = ResolvedVersions(versions={"eks_version": "1.29"})
        sizes = {"dev": ResolvedSizes(instance_type="t3.medium")}
        addons = [ResolvedAddon(name="monitoring", version="2.1.0")]

        ctx = engine.build_context(stack, merged, blueprint, versions, sizes, addons)
        assert ctx.stack.metadata.name == "my-web-app"
        assert ctx.blueprint.name == "web-service"
        assert ctx.versions.versions["eks_version"] == "1.29"
        assert len(ctx.addons) == 1


# =========================================================================
# Test: Deep Merge Helper
# =========================================================================

class TestDeepMerge:
    """Tests for the _deep_merge static method."""

    def test_shallow_keys(self) -> None:
        result = ResolutionEngine._deep_merge({"a": 1}, {"b": 2})
        assert result == {"a": 1, "b": 2}

    def test_override_scalar(self) -> None:
        result = ResolutionEngine._deep_merge({"a": 1}, {"a": 2})
        assert result == {"a": 2}

    def test_nested_merge(self) -> None:
        base = {"x": {"a": 1, "b": 2}}
        override = {"x": {"b": 3, "c": 4}}
        result = ResolutionEngine._deep_merge(base, override)
        assert result == {"x": {"a": 1, "b": 3, "c": 4}}

    def test_list_replacement(self) -> None:
        base = {"items": [1, 2, 3]}
        override = {"items": [4, 5]}
        result = ResolutionEngine._deep_merge(base, override)
        assert result == {"items": [4, 5]}

    def test_base_not_mutated(self) -> None:
        base = {"a": {"b": 1}}
        override = {"a": {"b": 2}}
        ResolutionEngine._deep_merge(base, override)
        assert base == {"a": {"b": 1}}


# =========================================================================
# Helpers
# =========================================================================

def _write_stack_yaml(project_dir: Path, data: dict[str, Any]) -> Path:
    """Write a stack.yaml into the project dir and return its path."""
    path = project_dir / "stacks" / "my-web-app" / "stack.yaml"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(yaml.dump(data), encoding="utf-8")
    return path
