"""
TerraForge CLI entry point.

Provides commands for generating Terraform modules, validating schemas,
and generating documentation from declarative YAML schemas.
"""

import os
import sys
from pathlib import Path
from typing import Optional

import click

from generator import __version__
from generator.parser import SchemaParser, SchemaValidationError
from generator.resolver import DependencyResolver, CircularDependencyError
from generator.emitter import TemplateEmitter


def _collect_schema_paths(schema_dir: str, single_schema: Optional[str] = None) -> list[Path]:
    """Collect schema file paths from a directory or a single file."""
    if single_schema:
        path = Path(single_schema)
        if not path.exists():
            raise click.ClickException(f"Schema file not found: {single_schema}")
        return [path]

    schema_path = Path(schema_dir)
    if not schema_path.is_dir():
        raise click.ClickException(f"Schema directory not found: {schema_dir}")

    paths = sorted(schema_path.glob("*.yaml")) + sorted(schema_path.glob("*.yml"))
    if not paths:
        raise click.ClickException(f"No YAML schema files found in {schema_dir}")
    return paths


@click.group()
@click.version_option(version=__version__, prog_name="terrforge")
def cli():
    """TerraForge - Generate production-ready Terraform modules from schemas."""
    pass


@cli.command()
@click.option(
    "--schema-dir",
    type=click.Path(exists=False),
    default="schemas",
    help="Directory containing YAML schema files.",
)
@click.option(
    "--output-dir",
    type=click.Path(),
    default="output",
    help="Directory to write generated Terraform modules.",
)
@click.option(
    "--validate/--no-validate",
    default=True,
    help="Validate schemas against meta-schema before generation.",
)
@click.option(
    "--dry-run",
    is_flag=True,
    default=False,
    help="Show what would be generated without writing files.",
)
@click.option(
    "--schema",
    "single_schema",
    type=click.Path(exists=False),
    default=None,
    help="Path to a single schema file to generate.",
)
def generate(schema_dir: str, output_dir: str, validate: bool, dry_run: bool, single_schema: Optional[str]):
    """Generate Terraform modules from YAML schemas."""
    try:
        schema_paths = _collect_schema_paths(schema_dir, single_schema)
    except click.ClickException:
        raise
    except Exception as exc:
        raise click.ClickException(str(exc))

    parser = SchemaParser()
    schemas = []

    click.echo(f"Loading {len(schema_paths)} schema(s)...")

    for path in schema_paths:
        try:
            schema = parser.load(path)
            if validate:
                parser.validate(schema)
            schemas.append(schema)
            click.echo(f"  [OK] {path.name}")
        except SchemaValidationError as exc:
            click.echo(f"  [FAIL] {path.name}: {exc}", err=True)
            sys.exit(1)
        except Exception as exc:
            click.echo(f"  [ERROR] {path.name}: {exc}", err=True)
            sys.exit(1)

    # Resolve dependency ordering
    resolver = DependencyResolver()
    try:
        ordered_schemas = resolver.resolve(schemas)
    except CircularDependencyError as exc:
        click.echo(f"Circular dependency detected: {exc}", err=True)
        sys.exit(1)

    # Emit Terraform files
    emitter = TemplateEmitter(output_dir=output_dir, dry_run=dry_run)
    total_files = 0

    for schema in ordered_schemas:
        module_name = schema["metadata"]["name"]
        click.echo(f"Generating module: {module_name}")
        files_written = emitter.render_module(schema)
        total_files += files_written
        if dry_run:
            click.echo(f"  (dry-run) Would write {files_written} file(s)")
        else:
            click.echo(f"  Wrote {files_written} file(s)")

    click.echo(f"\nDone. {'Would generate' if dry_run else 'Generated'} {total_files} file(s) "
               f"for {len(ordered_schemas)} module(s).")


@cli.command()
@click.option(
    "--schema-dir",
    type=click.Path(exists=True),
    default="schemas",
    help="Directory containing YAML schema files.",
)
def validate(schema_dir: str):
    """Validate schemas against the meta-schema."""
    schema_paths = _collect_schema_paths(schema_dir)
    parser = SchemaParser()
    errors = 0

    click.echo(f"Validating {len(schema_paths)} schema(s)...")

    for path in schema_paths:
        try:
            schema = parser.load(path)
            parser.validate(schema)
            click.echo(f"  [VALID] {path.name}")
        except SchemaValidationError as exc:
            click.echo(f"  [INVALID] {path.name}: {exc}", err=True)
            errors += 1
        except Exception as exc:
            click.echo(f"  [ERROR] {path.name}: {exc}", err=True)
            errors += 1

    if errors:
        click.echo(f"\n{errors} schema(s) failed validation.", err=True)
        sys.exit(1)
    else:
        click.echo(f"\nAll {len(schema_paths)} schema(s) are valid.")


@cli.command()
@click.option(
    "--schema-dir",
    type=click.Path(exists=True),
    default="schemas",
    help="Directory containing YAML schema files.",
)
@click.option(
    "--output",
    type=click.Path(),
    default="docs/index.md",
    help="Output path for the documentation index.",
)
def docs(schema_dir: str, output: str):
    """Generate documentation index from schemas."""
    from generator.plugins.documentation import DocumentationPlugin

    schema_paths = _collect_schema_paths(schema_dir)
    parser = SchemaParser()
    schemas = []

    click.echo(f"Parsing {len(schema_paths)} schema(s) for documentation...")

    for path in schema_paths:
        try:
            schema = parser.load(path)
            schemas.append(schema)
        except Exception as exc:
            click.echo(f"  [ERROR] {path.name}: {exc}", err=True)
            sys.exit(1)

    doc_plugin = DocumentationPlugin()
    output_path = Path(output)
    output_path.parent.mkdir(parents=True, exist_ok=True)

    index_content = doc_plugin.generate_index(schemas)
    output_path.write_text(index_content, encoding="utf-8")
    click.echo(f"Documentation index written to {output}")

    # Also generate per-module docs
    for schema in schemas:
        module_name = schema["metadata"]["name"]
        module_doc = doc_plugin.generate_module_readme(schema)
        module_doc_path = output_path.parent / f"{module_name}.md"
        module_doc_path.write_text(module_doc, encoding="utf-8")
        click.echo(f"  Generated docs for {module_name}")

    click.echo(f"\nDone. Generated documentation for {len(schemas)} module(s).")


def main():
    """Main entry point for the CLI."""
    cli()


if __name__ == "__main__":
    main()
