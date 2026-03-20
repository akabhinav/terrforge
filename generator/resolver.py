"""
TerraForge Cross-Reference Resolver.

Resolves dependency ordering between schemas and handles resource
references (e.g., subnet references vpc).
"""

from __future__ import annotations

from collections import defaultdict, deque
from typing import Any


class CircularDependencyError(Exception):
    """Raised when circular dependencies are detected between schemas."""
    pass


class UnresolvedDependencyError(Exception):
    """Raised when a dependency cannot be resolved."""
    pass


class DependencyResolver:
    """
    Resolves dependency ordering for TerraForge schemas.

    Uses topological sorting (Kahn's algorithm) to determine the correct
    order for generating modules, ensuring that dependencies are generated
    before the modules that depend on them.
    """

    def __init__(self, strict: bool = False):
        """
        Initialize the resolver.

        Args:
            strict: If True, raise an error for unresolved dependencies.
                    If False, warn but continue.
        """
        self._strict = strict

    def resolve(self, schemas: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """
        Sort schemas in dependency order using topological sort.

        Args:
            schemas: List of raw schema dicts.

        Returns:
            Schemas sorted so that dependencies come before dependents.

        Raises:
            CircularDependencyError: If a circular dependency is detected.
            UnresolvedDependencyError: If strict mode and a dependency is missing.
        """
        if not schemas:
            return []

        # Build name -> schema mapping
        schema_map: dict[str, dict[str, Any]] = {}
        for schema in schemas:
            name = schema.get("metadata", {}).get("name", "")
            if name:
                schema_map[name] = schema

        # Build adjacency list and in-degree count
        graph: dict[str, list[str]] = defaultdict(list)
        in_degree: dict[str, int] = {name: 0 for name in schema_map}

        for name, schema in schema_map.items():
            deps = schema.get("spec", {}).get("dependencies", [])
            for dep in deps:
                dep_name = dep.get("name", "")
                if dep_name in schema_map:
                    graph[dep_name].append(name)
                    in_degree[name] = in_degree.get(name, 0) + 1
                elif self._strict:
                    raise UnresolvedDependencyError(
                        f"Schema '{name}' depends on '{dep_name}' which is not loaded."
                    )

        # Kahn's algorithm for topological sort
        queue: deque[str] = deque()
        for name, degree in in_degree.items():
            if degree == 0:
                queue.append(name)

        sorted_names: list[str] = []
        while queue:
            node = queue.popleft()
            sorted_names.append(node)
            for neighbor in graph[node]:
                in_degree[neighbor] -= 1
                if in_degree[neighbor] == 0:
                    queue.append(neighbor)

        if len(sorted_names) != len(schema_map):
            # Find the cycle
            remaining = set(schema_map.keys()) - set(sorted_names)
            cycle = self._find_cycle(graph, remaining)
            raise CircularDependencyError(
                f"Circular dependency detected among: {' -> '.join(cycle)}"
            )

        return [schema_map[name] for name in sorted_names]

    def _find_cycle(
        self, graph: dict[str, list[str]], nodes: set[str]
    ) -> list[str]:
        """
        Find a cycle in the graph among the given nodes.

        Args:
            graph: Adjacency list.
            nodes: Set of nodes known to be in a cycle.

        Returns:
            List of node names forming the cycle.
        """
        visited: set[str] = set()
        rec_stack: set[str] = set()
        path: list[str] = []

        def dfs(node: str) -> bool:
            visited.add(node)
            rec_stack.add(node)
            path.append(node)

            for neighbor in graph.get(node, []):
                if neighbor not in nodes:
                    continue
                if neighbor not in visited:
                    if dfs(neighbor):
                        return True
                elif neighbor in rec_stack:
                    cycle_start = path.index(neighbor)
                    path.append(neighbor)
                    return True

            path.pop()
            rec_stack.discard(node)
            return False

        for node in nodes:
            if node not in visited:
                if dfs(node):
                    return path
                path.clear()

        return list(nodes)

    def get_dependency_tree(self, schemas: list[dict[str, Any]]) -> dict[str, list[str]]:
        """
        Build a dependency tree showing what each schema depends on.

        Args:
            schemas: List of raw schema dicts.

        Returns:
            Dict mapping schema name to list of dependency names.
        """
        tree: dict[str, list[str]] = {}
        for schema in schemas:
            name = schema.get("metadata", {}).get("name", "")
            deps = schema.get("spec", {}).get("dependencies", [])
            tree[name] = [d.get("name", "") for d in deps if d.get("name")]
        return tree

    def get_reverse_dependencies(self, schemas: list[dict[str, Any]]) -> dict[str, list[str]]:
        """
        Build a reverse dependency map showing what depends on each schema.

        Args:
            schemas: List of raw schema dicts.

        Returns:
            Dict mapping schema name to list of schemas that depend on it.
        """
        reverse: dict[str, list[str]] = defaultdict(list)
        for schema in schemas:
            name = schema.get("metadata", {}).get("name", "")
            deps = schema.get("spec", {}).get("dependencies", [])
            for dep in deps:
                dep_name = dep.get("name", "")
                if dep_name:
                    reverse[dep_name].append(name)
        return dict(reverse)
