"""
DAG Resolver for TerraForge multi-stack dependencies.

Builds a directed acyclic graph from stack references, performs topological
sorting for execution order, identifies parallel execution batches, and
detects circular dependencies.
"""

from __future__ import annotations

from collections import defaultdict, deque
from dataclasses import dataclass, field
from typing import Any


@dataclass
class StackNode:
    """Represents a single stack in the dependency graph."""

    name: str
    dependencies: list[str] = field(default_factory=list)
    outputs: dict[str, Any] = field(default_factory=dict)
    metadata: dict[str, Any] = field(default_factory=dict)


class CircularDependencyError(Exception):
    """Raised when a circular dependency is detected in the stack graph."""

    def __init__(self, cycle: list[str]) -> None:
        self.cycle = cycle
        cycle_path = " -> ".join(cycle)
        super().__init__(f"Circular dependency detected: {cycle_path}")


class MissingDependencyError(Exception):
    """Raised when a stack references a dependency that does not exist."""

    def __init__(self, stack: str, missing: str) -> None:
        self.stack = stack
        self.missing = missing
        super().__init__(
            f"Stack '{stack}' depends on '{missing}', which does not exist"
        )


class DAGResolver:
    """
    Resolves execution order for multi-stack Terraform deployments.

    Given a collection of stacks with inter-stack references, the resolver
    builds a dependency graph, validates it, and produces an ordered list
    of execution batches where each batch can run in parallel.
    """

    def __init__(self) -> None:
        self._nodes: dict[str, StackNode] = {}
        self._adjacency: dict[str, set[str]] = defaultdict(set)
        self._reverse_adjacency: dict[str, set[str]] = defaultdict(set)

    def add_stack(self, node: StackNode) -> None:
        """Register a stack node in the graph."""
        self._nodes[node.name] = node
        # Ensure the node appears in adjacency even with no deps
        if node.name not in self._adjacency:
            self._adjacency[node.name] = set()

        for dep in node.dependencies:
            self._adjacency[dep].add(node.name)
            self._reverse_adjacency[node.name].add(dep)

    def build_graph(self, stacks: list[dict[str, Any]]) -> None:
        """
        Build the dependency graph from a list of stack definitions.

        Each stack dict should have at minimum:
            - name: str
            - dependencies: list[str]  (optional)
            - outputs: dict  (optional)
        """
        for stack_def in stacks:
            node = StackNode(
                name=stack_def["name"],
                dependencies=stack_def.get("dependencies", []),
                outputs=stack_def.get("outputs", {}),
                metadata=stack_def.get("metadata", {}),
            )
            self.add_stack(node)

    def validate(self) -> None:
        """
        Validate the graph: check for missing dependencies and cycles.

        Raises:
            MissingDependencyError: If a dependency target does not exist.
            CircularDependencyError: If a cycle is detected.
        """
        # Check for missing dependencies
        for name, node in self._nodes.items():
            for dep in node.dependencies:
                if dep not in self._nodes:
                    raise MissingDependencyError(name, dep)

        # Check for circular dependencies
        cycle = self._detect_cycle()
        if cycle:
            raise CircularDependencyError(cycle)

    def topological_sort(self) -> list[str]:
        """
        Return a topological ordering of stacks using Kahn's algorithm.

        Returns:
            Ordered list of stack names such that all dependencies of a
            stack appear before it in the list.

        Raises:
            CircularDependencyError: If the graph contains a cycle.
        """
        in_degree: dict[str, int] = {name: 0 for name in self._nodes}
        for name, node in self._nodes.items():
            for dep in node.dependencies:
                in_degree[name] = in_degree.get(name, 0)
                # dep -> name edge means name has an incoming edge
            in_degree[name] = len(node.dependencies)

        queue: deque[str] = deque()
        for name, degree in in_degree.items():
            if degree == 0:
                queue.append(name)

        result: list[str] = []
        while queue:
            current = queue.popleft()
            result.append(current)

            for dependent in self._adjacency.get(current, set()):
                in_degree[dependent] -= 1
                if in_degree[dependent] == 0:
                    queue.append(dependent)

        if len(result) != len(self._nodes):
            # Some nodes were not processed, meaning there is a cycle
            remaining = set(self._nodes.keys()) - set(result)
            cycle = self._find_cycle_in_subset(remaining)
            raise CircularDependencyError(cycle)

        return result

    def parallel_batches(self) -> list[list[str]]:
        """
        Identify groups of stacks that can be executed in parallel.

        Returns:
            List of batches, where each batch is a list of stack names
            that have no inter-dependencies and can run concurrently.
            Batches are ordered such that batch N must complete before
            batch N+1 starts.
        """
        in_degree: dict[str, int] = {}
        for name, node in self._nodes.items():
            in_degree[name] = len(node.dependencies)

        remaining = set(self._nodes.keys())
        batches: list[list[str]] = []

        while remaining:
            # Find all nodes with no unmet dependencies
            batch = [
                name for name in remaining if in_degree.get(name, 0) == 0
            ]

            if not batch:
                # All remaining nodes have unmet deps => cycle
                cycle = self._find_cycle_in_subset(remaining)
                raise CircularDependencyError(cycle)

            batch.sort()  # Deterministic ordering within batch
            batches.append(batch)

            # Remove batch nodes and decrement in-degrees of dependents
            for name in batch:
                remaining.discard(name)
                for dependent in self._adjacency.get(name, set()):
                    if dependent in remaining:
                        in_degree[dependent] -= 1

        return batches

    def get_dependents(self, stack_name: str) -> set[str]:
        """Return the set of stacks that directly depend on the given stack."""
        return set(self._adjacency.get(stack_name, set()))

    def get_dependencies(self, stack_name: str) -> set[str]:
        """Return the set of stacks that the given stack directly depends on."""
        if stack_name in self._nodes:
            return set(self._nodes[stack_name].dependencies)
        return set()

    def get_all_downstream(self, stack_name: str) -> set[str]:
        """Return all stacks transitively dependent on the given stack."""
        visited: set[str] = set()
        queue = deque([stack_name])
        while queue:
            current = queue.popleft()
            for dependent in self._adjacency.get(current, set()):
                if dependent not in visited:
                    visited.add(dependent)
                    queue.append(dependent)
        return visited

    def _detect_cycle(self) -> list[str] | None:
        """Detect a cycle using DFS-based coloring. Returns the cycle path or None."""
        WHITE, GRAY, BLACK = 0, 1, 2
        color: dict[str, int] = {name: WHITE for name in self._nodes}
        parent: dict[str, str | None] = {name: None for name in self._nodes}

        def dfs(node: str) -> list[str] | None:
            color[node] = GRAY
            for dep in self._nodes[node].dependencies:
                if dep not in color:
                    continue
                if color[dep] == GRAY:
                    # Back edge found — reconstruct cycle
                    cycle = [dep, node]
                    current = node
                    while parent[current] is not None and parent[current] != dep:
                        current = parent[current]  # type: ignore[assignment]
                        cycle.append(current)
                    cycle.append(dep)
                    cycle.reverse()
                    return cycle
                if color[dep] == WHITE:
                    parent[dep] = node
                    result = dfs(dep)
                    if result:
                        return result
            color[node] = BLACK
            return None

        for name in self._nodes:
            if color[name] == WHITE:
                result = dfs(name)
                if result:
                    return result
        return None

    def _find_cycle_in_subset(self, subset: set[str]) -> list[str]:
        """Find a cycle within a subset of nodes (used after topological sort fails)."""
        visited: set[str] = set()
        path: list[str] = []

        def dfs(node: str) -> list[str] | None:
            if node in visited:
                idx = path.index(node) if node in path else 0
                return path[idx:] + [node]
            visited.add(node)
            path.append(node)
            for dep in self._nodes[node].dependencies:
                if dep in subset:
                    result = dfs(dep)
                    if result:
                        return result
            path.pop()
            return None

        for name in subset:
            visited.clear()
            path.clear()
            result = dfs(name)
            if result:
                return result
        return list(subset)  # Fallback
