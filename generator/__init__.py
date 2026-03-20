"""
TerraForge Platform Code Generator.

Generates production-ready Terraform modules from declarative YAML schemas.
"""

__version__ = "0.1.0"
__author__ = "TerraForge Team"

from generator.parser import SchemaParser
from generator.resolver import DependencyResolver
from generator.emitter import TemplateEmitter

__all__ = [
    "__version__",
    "SchemaParser",
    "DependencyResolver",
    "TemplateEmitter",
]
