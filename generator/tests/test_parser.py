"""
Unit tests for the TerraForge schema parser.
"""

import os
from pathlib import Path

import pytest
import yaml

from generator.parser import (
    Dependency,
    Feature,
    InputField,
    NestedBlock,
    OutputField,
    ParsedSchema,
    SchemaLoadError,
    SchemaParser,
    SchemaValidationError,
)


FIXTURES_DIR = Path(__file__).parent / "fixtures"


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------


@pytest.fixture
def parser():
    """Create a fresh SchemaParser instance."""
    return SchemaParser()


@pytest.fixture
def s3_schema_path():
    return FIXTURES_DIR / "s3_bucket.yaml"


@pytest.fixture
def eks_schema_path():
    return FIXTURES_DIR / "eks_cluster.yaml"


@pytest.fixture
def s3_schema(parser, s3_schema_path):
    """Load the S3 bucket schema."""
    return parser.load(s3_schema_path)


@pytest.fixture
def eks_schema(parser, eks_schema_path):
    """Load the EKS cluster schema."""
    return parser.load(eks_schema_path)


@pytest.fixture
def minimal_schema():
    """Create a minimal valid schema dict."""
    return {
        "apiVersion": "terrforge.io/v1alpha1",
        "kind": "TerraformModule",
        "metadata": {
            "name": "test-module",
            "description": "Test module.",
            "version": "0.1.0",
        },
        "spec": {
            "provider": {
                "name": "aws",
                "source": "hashicorp/aws",
                "version": ">= 5.0",
                "resource_type": "aws_test_resource",
            },
        },
    }


# ---------------------------------------------------------------------------
# Loading Tests
# ---------------------------------------------------------------------------


class TestSchemaLoading:
    def test_load_s3_schema(self, parser, s3_schema_path):
        schema = parser.load(s3_schema_path)
        assert schema["metadata"]["name"] == "s3-bucket"
        assert schema["apiVersion"] == "terrforge.io/v1alpha1"

    def test_load_eks_schema(self, parser, eks_schema_path):
        schema = parser.load(eks_schema_path)
        assert schema["metadata"]["name"] == "eks-cluster"
        assert schema["metadata"]["version"] == "2.1.0"

    def test_load_nonexistent_file(self, parser):
        with pytest.raises(SchemaLoadError, match="not found"):
            parser.load("/nonexistent/path/schema.yaml")

    def test_load_stores_in_cache(self, parser, s3_schema_path):
        parser.load(s3_schema_path)
        assert "s3-bucket" in parser.loaded_schemas

    def test_load_directory(self, parser):
        schemas = parser.load_directory(FIXTURES_DIR)
        assert len(schemas) >= 2
        names = [s["metadata"]["name"] for s in schemas]
        assert "s3-bucket" in names
        assert "eks-cluster" in names

    def test_load_invalid_directory(self, parser):
        with pytest.raises(SchemaLoadError, match="Not a directory"):
            parser.load_directory("/nonexistent/directory")

    def test_load_invalid_yaml(self, parser, tmp_path):
        bad_file = tmp_path / "bad.yaml"
        bad_file.write_text("{{invalid yaml content")
        with pytest.raises(SchemaLoadError, match="Failed to parse"):
            parser.load(bad_file)

    def test_load_non_mapping_yaml(self, parser, tmp_path):
        list_file = tmp_path / "list.yaml"
        list_file.write_text("- item1\n- item2\n")
        with pytest.raises(SchemaLoadError, match="YAML mapping"):
            parser.load(list_file)


# ---------------------------------------------------------------------------
# Validation Tests
# ---------------------------------------------------------------------------


class TestSchemaValidation:
    def test_validate_s3_schema(self, parser, s3_schema):
        # Should not raise
        parser.validate(s3_schema)

    def test_validate_eks_schema(self, parser, eks_schema):
        parser.validate(eks_schema)

    def test_validate_minimal_schema(self, parser, minimal_schema):
        parser.validate(minimal_schema)

    def test_validate_missing_apiversion(self, parser, minimal_schema):
        del minimal_schema["apiVersion"]
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_invalid_apiversion(self, parser, minimal_schema):
        minimal_schema["apiVersion"] = "invalid/v999"
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_missing_metadata(self, parser, minimal_schema):
        del minimal_schema["metadata"]
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_missing_metadata_name(self, parser, minimal_schema):
        del minimal_schema["metadata"]["name"]
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_invalid_metadata_name(self, parser, minimal_schema):
        minimal_schema["metadata"]["name"] = "Invalid Name!"
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_missing_spec(self, parser, minimal_schema):
        del minimal_schema["spec"]
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)

    def test_validate_missing_provider(self, parser, minimal_schema):
        del minimal_schema["spec"]["provider"]
        with pytest.raises(SchemaValidationError):
            parser.validate(minimal_schema)


# ---------------------------------------------------------------------------
# Parsing Tests
# ---------------------------------------------------------------------------


class TestSchemaParsing:
    def test_parse_s3_metadata(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert isinstance(parsed, ParsedSchema)
        assert parsed.name == "s3-bucket"
        assert parsed.version == "1.0.0"
        assert parsed.provider_name == "aws"
        assert parsed.resource_type == "aws_s3_bucket"

    def test_parse_s3_required_inputs(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert len(parsed.required_inputs) == 1
        bucket_name = parsed.required_inputs[0]
        assert isinstance(bucket_name, InputField)
        assert bucket_name.name == "bucket_name"
        assert bucket_name.type == "string"
        assert bucket_name.tf_argument == "bucket"
        assert bucket_name.validation is not None

    def test_parse_s3_optional_inputs(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert len(parsed.optional_inputs) == 3
        names = [i.name for i in parsed.optional_inputs]
        assert "acl" in names
        assert "force_destroy" in names
        assert "versioning_enabled" in names

    def test_parse_s3_outputs(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert len(parsed.outputs) == 3
        assert parsed.outputs[0].name == "bucket_id"
        assert isinstance(parsed.outputs[0], OutputField)

    def test_parse_s3_features(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert len(parsed.features) == 1
        logging_feat = parsed.features[0]
        assert isinstance(logging_feat, Feature)
        assert logging_feat.name == "logging"
        assert logging_feat.default is False
        assert len(logging_feat.inputs) == 2

    def test_parse_s3_compliance(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert parsed.compliance["encryption"] == "required"
        assert parsed.compliance["public_access"] == "deny"

    def test_parse_s3_lifecycle(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        assert parsed.lifecycle["prevent_destroy"] is True
        assert parsed.lifecycle["ignore_changes"] == ["tags"]

    def test_parse_eks_dependencies(self, parser, eks_schema):
        parsed = parser.parse(eks_schema)
        assert len(parsed.dependencies) == 2
        dep_names = [d.name for d in parsed.dependencies]
        assert "vpc" in dep_names
        assert "subnets" in dep_names

    def test_parse_eks_nested_blocks(self, parser, eks_schema):
        parsed = parser.parse(eks_schema)
        assert len(parsed.nested_blocks) >= 3
        block_names = [b.name for b in parsed.nested_blocks]
        assert "vpc_config" in block_names
        assert "encryption_config" in block_names
        assert "kubernetes_network_config" in block_names

    def test_parse_eks_nested_block_attributes(self, parser, eks_schema):
        parsed = parser.parse(eks_schema)
        vpc_config = next(b for b in parsed.nested_blocks if b.name == "vpc_config")
        assert len(vpc_config.attributes) == 5
        attr_names = [a.name for a in vpc_config.attributes]
        assert "subnet_ids" in attr_names
        assert "endpoint_private_access" in attr_names

    def test_parse_eks_conditional_block(self, parser, eks_schema):
        parsed = parser.parse(eks_schema)
        enc_block = next(b for b in parsed.nested_blocks if b.name == "encryption_config")
        assert enc_block.condition == "var.kms_key_arn != null"

    def test_parse_default_values(self, parser, s3_schema):
        parsed = parser.parse(s3_schema)
        acl = next(i for i in parsed.optional_inputs if i.name == "acl")
        assert acl.default == "private"
        force = next(i for i in parsed.optional_inputs if i.name == "force_destroy")
        assert force.default is False


# ---------------------------------------------------------------------------
# Cross-Reference Tests
# ---------------------------------------------------------------------------


class TestCrossReferences:
    def test_resolve_references(self, parser, s3_schema, eks_schema):
        resolved = parser.resolve_references(eks_schema)
        deps = resolved["spec"]["dependencies"]
        # vpc and subnets are not loaded as separate schemas, so should be unresolved
        for dep in deps:
            assert dep.get("_resolved") is False

    def test_resolve_references_with_loaded(self, parser, s3_schema_path, eks_schema_path):
        # Load both schemas
        s3 = parser.load(s3_schema_path)
        eks = parser.load(eks_schema_path)

        # Now if we had a schema that depends on s3-bucket, it would resolve
        assert "s3-bucket" in parser.loaded_schemas
        assert "eks-cluster" in parser.loaded_schemas

    def test_get_loaded_schema(self, parser, s3_schema_path):
        parser.load(s3_schema_path)
        schema = parser.get_loaded_schema("s3-bucket")
        assert schema is not None
        assert schema["metadata"]["name"] == "s3-bucket"

    def test_get_nonexistent_schema(self, parser):
        assert parser.get_loaded_schema("nonexistent") is None


# ---------------------------------------------------------------------------
# Dataclass Tests
# ---------------------------------------------------------------------------


class TestDataclasses:
    def test_input_field_from_dict(self):
        data = {
            "name": "test_input",
            "type": "string",
            "description": "A test input.",
            "default": "hello",
            "sensitive": True,
            "validation": {"regex": "^[a-z]+$", "error_message": "Must be lowercase."},
            "tf_argument": "test_arg",
        }
        field = InputField.from_dict(data)
        assert field.name == "test_input"
        assert field.type == "string"
        assert field.default == "hello"
        assert field.sensitive is True
        assert field.validation["regex"] == "^[a-z]+$"
        assert field.tf_argument == "test_arg"

    def test_input_field_from_dict_minimal(self):
        data = {"name": "simple", "type": "number"}
        field = InputField.from_dict(data)
        assert field.name == "simple"
        assert field.description == ""
        assert field.default is None
        assert field.sensitive is False

    def test_output_field_from_dict(self):
        data = {
            "name": "test_output",
            "value": "aws_test.this.id",
            "description": "Test output.",
            "sensitive": True,
        }
        field = OutputField.from_dict(data)
        assert field.name == "test_output"
        assert field.sensitive is True

    def test_nested_block_from_dict(self):
        data = {
            "name": "vpc_config",
            "dynamic": True,
            "for_each": "var.vpc_configs",
            "attributes": [
                {"name": "subnet_id", "type": "string"},
            ],
        }
        block = NestedBlock.from_dict(data)
        assert block.name == "vpc_config"
        assert block.dynamic is True
        assert block.for_each == "var.vpc_configs"
        assert len(block.attributes) == 1

    def test_dependency_from_dict(self):
        data = {"name": "vpc", "type": "aws_vpc", "attribute": "vpc_id"}
        dep = Dependency.from_dict(data)
        assert dep.name == "vpc"
        assert dep.type == "aws_vpc"

    def test_feature_from_dict(self):
        data = {
            "description": "Enable logging.",
            "default": True,
            "inputs": [{"name": "log_level", "type": "string"}],
        }
        feat = Feature.from_dict("logging", data)
        assert feat.name == "logging"
        assert feat.default is True
        assert len(feat.inputs) == 1
