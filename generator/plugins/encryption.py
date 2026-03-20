"""
TerraForge Encryption Plugin.

Injects encryption configuration into generated modules when
compliance.encryption is set to "required".
"""

from __future__ import annotations

from typing import Any, Optional

from generator.parser import ParsedSchema
from generator.plugins import PluginBase


# Resource type -> encryption configuration mapping
ENCRYPTION_CONFIG: dict[str, dict[str, Any]] = {
    "aws_s3_bucket": {
        "block_name": "server_side_encryption_configuration",
        "nested": {
            "rule": {
                "apply_server_side_encryption_by_default": {
                    "sse_algorithm": "aws:kms",
                    "kms_master_key_id_ref": "var.kms_key_arn",
                },
                "bucket_key_enabled": True,
            },
        },
    },
    "aws_rds_instance": {
        "argument": "storage_encrypted",
        "value": True,
        "kms_argument": "kms_key_id",
        "kms_ref": "var.kms_key_arn",
    },
    "aws_ebs_volume": {
        "argument": "encrypted",
        "value": True,
        "kms_argument": "kms_key_id",
        "kms_ref": "var.kms_key_arn",
    },
    "aws_efs_file_system": {
        "argument": "encrypted",
        "value": True,
        "kms_argument": "kms_key_id",
        "kms_ref": "var.kms_key_arn",
    },
    "aws_sqs_queue": {
        "argument": "kms_master_key_id",
        "value_ref": "var.kms_key_arn",
    },
    "aws_sns_topic": {
        "argument": "kms_master_key_id",
        "value_ref": "var.kms_key_arn",
    },
    "aws_eks_cluster": {
        "block_name": "encryption_config",
        "nested": {
            "provider": {
                "key_arn_ref": "var.kms_key_arn",
            },
            "resources": ["secrets"],
        },
    },
}


class EncryptionPlugin(PluginBase):
    """
    Injects encryption configuration when compliance requires it.

    If the schema specifies compliance.encryption == "required", this plugin:
    1. Adds a kms_key_arn variable (if not already present).
    2. Adds the appropriate encryption block/argument for the resource type.
    3. Supports both KMS key ARN from context or from a dedicated variable.
    """

    @property
    def name(self) -> str:
        return "encryption"

    @property
    def description(self) -> str:
        return "Injects encryption configuration for compliance"

    def get_context(self, parsed: ParsedSchema) -> Optional[dict[str, Any]]:
        """
        Build encryption context for templates.

        Returns context only if encryption is required.
        """
        encryption_setting = parsed.compliance.get("encryption", "none")

        if encryption_setting not in ("required", "optional"):
            return None

        is_required = encryption_setting == "required"
        resource_type = parsed.resource_type
        config = ENCRYPTION_CONFIG.get(resource_type)

        ctx: dict[str, Any] = {
            "enabled": True,
            "required": is_required,
            "resource_type": resource_type,
            "kms_key_variable": self._build_kms_variable(is_required),
        }

        if config:
            ctx["config"] = config
            ctx["has_known_config"] = True

            if "block_name" in config:
                ctx["encryption_block"] = self._generate_encryption_block(
                    config, resource_type
                )
            elif "argument" in config:
                ctx["encryption_arguments"] = self._generate_encryption_arguments(config)
        else:
            ctx["has_known_config"] = False
            ctx["encryption_block"] = None
            ctx["encryption_arguments"] = None

        return ctx

    def _build_kms_variable(self, required: bool) -> dict[str, Any]:
        """Build the KMS key ARN variable definition."""
        var_def: dict[str, Any] = {
            "name": "kms_key_arn",
            "type": "string",
            "description": "ARN of the KMS key for encryption. "
                          "If not specified, the default AWS managed key is used.",
            "sensitive": False,
        }
        if not required:
            var_def["default"] = None
        return var_def

    def _generate_encryption_block(
        self, config: dict[str, Any], resource_type: str
    ) -> str:
        """Generate the HCL encryption block for block-style encryption."""
        block_name = config["block_name"]
        nested = config.get("nested", {})

        if resource_type == "aws_s3_bucket":
            return self._s3_encryption_block()
        elif resource_type == "aws_eks_cluster":
            return self._eks_encryption_block()
        else:
            return f"  # Encryption configuration for {block_name}\n"

    def _s3_encryption_block(self) -> str:
        """Generate S3 server-side encryption configuration block."""
        return textwrap.dedent("""\
            server_side_encryption_configuration {
                rule {
                  apply_server_side_encryption_by_default {
                    sse_algorithm     = var.kms_key_arn != null ? "aws:kms" : "AES256"
                    kms_master_key_id = var.kms_key_arn
                  }
                  bucket_key_enabled = true
                }
              }""")

    def _eks_encryption_block(self) -> str:
        """Generate EKS encryption configuration block."""
        return textwrap.dedent("""\
            encryption_config {
                provider {
                  key_arn = var.kms_key_arn
                }
                resources = ["secrets"]
              }""")

    def _generate_encryption_arguments(self, config: dict[str, Any]) -> list[dict[str, str]]:
        """Generate simple encryption arguments."""
        args = []

        if "argument" in config and "value" in config:
            args.append({
                "name": config["argument"],
                "value": "true" if config["value"] is True else str(config["value"]),
            })

        if "kms_argument" in config:
            args.append({
                "name": config["kms_argument"],
                "value": config.get("kms_ref", "var.kms_key_arn"),
            })

        if "value_ref" in config:
            args.append({
                "name": config["argument"],
                "value": config["value_ref"],
            })

        return args


import textwrap
