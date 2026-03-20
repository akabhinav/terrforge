"""
Unit tests for TerraForge plugins.
"""

from pathlib import Path

import pytest

from generator.parser import SchemaParser, ParsedSchema
from generator.plugins.tagging import TaggingPlugin
from generator.plugins.encryption import EncryptionPlugin
from generator.plugins.naming import NamingPlugin
from generator.plugins.documentation import DocumentationPlugin


FIXTURES_DIR = Path(__file__).parent / "fixtures"


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------


@pytest.fixture
def parser():
    return SchemaParser()


@pytest.fixture
def s3_schema(parser):
    return parser.load(FIXTURES_DIR / "s3_bucket.yaml")


@pytest.fixture
def eks_schema(parser):
    return parser.load(FIXTURES_DIR / "eks_cluster.yaml")


@pytest.fixture
def s3_parsed(parser, s3_schema):
    return parser.parse(s3_schema)


@pytest.fixture
def eks_parsed(parser, eks_schema):
    return parser.parse(eks_schema)


@pytest.fixture
def no_encryption_parsed(parser):
    schema = {
        "apiVersion": "terrforge.io/v1alpha1",
        "kind": "TerraformModule",
        "metadata": {"name": "simple-mod", "version": "0.1.0"},
        "spec": {
            "provider": {
                "name": "aws",
                "source": "hashicorp/aws",
                "version": ">= 5.0",
                "resource_type": "aws_lambda_function",
            },
            "compliance": {"encryption": "none"},
        },
    }
    return parser.parse(schema)


# ---------------------------------------------------------------------------
# TaggingPlugin Tests
# ---------------------------------------------------------------------------


class TestTaggingPlugin:
    def test_plugin_name(self):
        plugin = TaggingPlugin()
        assert plugin.name == "tagging"

    def test_get_context_returns_tags(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx is not None
        assert "standard_tags" in ctx
        assert "required_tags" in ctx
        assert "merge_expression" in ctx
        assert ctx["has_tags"] is True

    def test_standard_tags_content(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        tags = ctx["standard_tags"]
        assert "Project" in tags
        assert "Environment" in tags
        assert "ManagedBy" in tags
        assert "Module" in tags

    def test_standard_tags_expressions(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        tags = ctx["standard_tags"]
        assert tags["Project"] == "var.context.project"
        assert tags["Environment"] == "var.context.environment"
        assert '"terrforge"' in tags["ManagedBy"]

    def test_required_tags_include_compliance(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        required = ctx["required_tags"]
        # S3 schema has compliance tags: DataClassification, CostCenter
        assert "DataClassification" in required
        assert "CostCenter" in required

    def test_merge_expression(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx["merge_expression"] == "merge(local.standard_tags, var.tags)"

    def test_tag_locals_block(self, s3_parsed):
        plugin = TaggingPlugin()
        ctx = plugin.get_context(s3_parsed)
        block = ctx["tag_locals_block"]
        assert "standard_tags" in block
        assert "Project" in block
        assert "Environment" in block

    def test_custom_standard_tags(self, s3_parsed):
        plugin = TaggingPlugin(standard_tags=["Custom1", "Custom2"])
        ctx = plugin.get_context(s3_parsed)
        required = ctx["required_tags"]
        assert "Custom1" in required
        assert "Custom2" in required


# ---------------------------------------------------------------------------
# EncryptionPlugin Tests
# ---------------------------------------------------------------------------


class TestEncryptionPlugin:
    def test_plugin_name(self):
        plugin = EncryptionPlugin()
        assert plugin.name == "encryption"

    def test_encryption_required_s3(self, s3_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx is not None
        assert ctx["enabled"] is True
        assert ctx["required"] is True
        assert ctx["has_known_config"] is True

    def test_encryption_required_eks(self, eks_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(eks_parsed)
        assert ctx is not None
        assert ctx["enabled"] is True
        assert ctx["required"] is True

    def test_encryption_none_returns_none(self, no_encryption_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(no_encryption_parsed)
        assert ctx is None

    def test_kms_variable_required(self, s3_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(s3_parsed)
        kms_var = ctx["kms_key_variable"]
        assert kms_var["name"] == "kms_key_arn"
        assert kms_var["type"] == "string"
        # When required, no default
        assert "default" not in kms_var

    def test_s3_encryption_block(self, s3_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx["encryption_block"] is not None
        block = ctx["encryption_block"]
        assert "server_side_encryption_configuration" in block
        assert "aws:kms" in block

    def test_eks_encryption_block(self, eks_parsed):
        plugin = EncryptionPlugin()
        ctx = plugin.get_context(eks_parsed)
        assert ctx["encryption_block"] is not None
        block = ctx["encryption_block"]
        assert "encryption_config" in block
        assert "secrets" in block


# ---------------------------------------------------------------------------
# NamingPlugin Tests
# ---------------------------------------------------------------------------


class TestNamingPlugin:
    def test_plugin_name(self):
        plugin = NamingPlugin()
        assert plugin.name == "naming"

    def test_get_context_s3(self, s3_parsed):
        plugin = NamingPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx is not None
        assert "pattern" in ctx
        assert "suffix" in ctx
        assert "constraints" in ctx
        assert "name_expression" in ctx
        assert "name_locals_block" in ctx

    def test_suffix_extraction(self, s3_parsed):
        plugin = NamingPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx["suffix"] == "s3-bucket"

    def test_suffix_extraction_eks(self, eks_parsed):
        plugin = NamingPlugin()
        ctx = plugin.get_context(eks_parsed)
        assert ctx["suffix"] == "eks-cluster"

    def test_s3_constraints(self, s3_parsed):
        plugin = NamingPlugin()
        ctx = plugin.get_context(s3_parsed)
        constraints = ctx["constraints"]
        assert constraints["max_length"] == 63
        assert constraints["lowercase"] is True

    def test_name_locals_block(self, s3_parsed):
        plugin = NamingPlugin()
        ctx = plugin.get_context(s3_parsed)
        block = ctx["name_locals_block"]
        assert "resource_name" in block
        assert "sanitized_name" in block

    def test_sanitize_name_s3(self):
        result = NamingPlugin.sanitize_name(
            "My_Project_Bucket", "aws_s3_bucket"
        )
        assert result == "my-project-bucket"
        assert "_" not in result

    def test_sanitize_name_truncation(self):
        long_name = "a" * 200
        result = NamingPlugin.sanitize_name(long_name, "aws_s3_bucket")
        assert len(result) <= 63

    def test_sanitize_name_default(self):
        result = NamingPlugin.sanitize_name("valid-name")
        assert result == "valid-name"

    def test_custom_pattern(self, s3_parsed):
        plugin = NamingPlugin(pattern="{project}/{environment}/{suffix}")
        ctx = plugin.get_context(s3_parsed)
        assert ctx["pattern"] == "{project}/{environment}/{suffix}"


# ---------------------------------------------------------------------------
# DocumentationPlugin Tests
# ---------------------------------------------------------------------------


class TestDocumentationPlugin:
    def test_plugin_name(self):
        plugin = DocumentationPlugin()
        assert plugin.name == "documentation"

    def test_get_context(self, s3_parsed):
        plugin = DocumentationPlugin()
        ctx = plugin.get_context(s3_parsed)
        assert ctx is not None
        assert ctx["has_docs"] is True
        assert "inputs_table" in ctx
        assert "outputs_table" in ctx
        assert "compliance_summary" in ctx

    def test_generate_files(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        assert "README.md" in files
        content = files["README.md"]
        assert "s3-bucket" in content

    def test_readme_has_inputs_table(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        readme = files["README.md"]
        assert "bucket_name" in readme
        assert "| Name | Type |" in readme

    def test_readme_has_outputs_table(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        readme = files["README.md"]
        assert "bucket_id" in readme
        assert "bucket_arn" in readme

    def test_readme_has_compliance(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        readme = files["README.md"]
        assert "Encryption" in readme
        assert "required" in readme

    def test_readme_has_usage_example(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        readme = files["README.md"]
        assert "```hcl" in readme
        assert 'module "s3-bucket"' in readme

    def test_readme_has_features(self, s3_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(s3_parsed)
        readme = files["README.md"]
        assert "logging" in readme

    def test_eks_readme(self, eks_parsed):
        plugin = DocumentationPlugin()
        files = plugin.generate_files(eks_parsed)
        readme = files["README.md"]
        assert "eks-cluster" in readme
        assert "cluster_name" in readme
        assert "Dependencies" in readme

    def test_generate_index(self, s3_schema, eks_schema):
        plugin = DocumentationPlugin()
        index = plugin.generate_index([s3_schema, eks_schema])
        assert "Module Index" in index
        assert "s3-bucket" in index
        assert "eks-cluster" in index

    def test_example_values(self):
        assert DocumentationPlugin._example_value("string") == '"example"'
        assert DocumentationPlugin._example_value("number") == "42"
        assert DocumentationPlugin._example_value("bool") == "true"
        assert DocumentationPlugin._example_value("unknown_type") == '"..."'

    def test_readme_from_raw_schema(self, s3_schema):
        plugin = DocumentationPlugin()
        readme = plugin.generate_module_readme(s3_schema)
        assert "s3-bucket" in readme


# ---------------------------------------------------------------------------
# Plugin Integration Tests
# ---------------------------------------------------------------------------


class TestPluginIntegration:
    def test_all_plugins_have_name(self):
        plugins = [TaggingPlugin(), EncryptionPlugin(), NamingPlugin(), DocumentationPlugin()]
        names = [p.name for p in plugins]
        assert len(names) == len(set(names)), "Plugin names must be unique"

    def test_all_plugins_work_with_s3(self, s3_parsed):
        plugins = [TaggingPlugin(), EncryptionPlugin(), NamingPlugin(), DocumentationPlugin()]
        for plugin in plugins:
            # Should not raise
            ctx = plugin.get_context(s3_parsed)

    def test_all_plugins_work_with_eks(self, eks_parsed):
        plugins = [TaggingPlugin(), EncryptionPlugin(), NamingPlugin(), DocumentationPlugin()]
        for plugin in plugins:
            ctx = plugin.get_context(eks_parsed)
