"""
TerraForge Lifecycle Plane - Auto-PR Creator

Creates git branches for lifecycle upgrades, applies stack.yaml diffs,
opens pull requests with generated bodies, and tracks PR state.
"""

from __future__ import annotations

import logging
import json
import subprocess
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import MigrationPlan, PRState, WaveTarget
from lifecycle.planner.pr_body_gen import PRBodyGenerator

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

@dataclass
class PRCreatorConfig:
    """Configuration for auto-PR creation."""

    github_token: str = ""
    repo: str = ""  # e.g. "org/infra"
    base_branch: str = "main"
    branch_prefix: str = "lifecycle/"
    draft: bool = True
    labels: List[str] = field(default_factory=lambda: ["lifecycle", "automated"])
    reviewers: List[str] = field(default_factory=list)
    work_dir: Path = field(default_factory=lambda: Path("."))
    dry_run: bool = False


# ---------------------------------------------------------------------------
# PR tracking record
# ---------------------------------------------------------------------------

@dataclass
class PRRecord:
    """Tracks the state of a created PR."""

    plan_id: str = ""
    team: str = ""
    stack: str = ""
    branch: str = ""
    pr_number: Optional[int] = None
    pr_url: Optional[str] = None
    state: PRState = PRState.DRAFT
    created_at: Optional[datetime] = None
    merged_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# PR Creator
# ---------------------------------------------------------------------------

class PRCreator:
    """Creates and manages pull requests for lifecycle upgrades."""

    def __init__(
        self,
        config: PRCreatorConfig,
        body_generator: Optional[PRBodyGenerator] = None,
    ) -> None:
        self.config = config
        self.body_gen = body_generator or PRBodyGenerator()
        self.records: List[PRRecord] = []

    # ----- public API ------------------------------------------------------

    def create_pr(self, plan: MigrationPlan) -> PRRecord:
        """Create a full PR for the given migration plan."""
        branch = self._branch_name(plan)
        record = PRRecord(
            plan_id=plan.id,
            team=plan.team,
            stack=plan.stack,
            branch=branch,
        )

        try:
            self._create_branch(branch)
            self._apply_changes(plan, branch)
            self._commit_changes(branch, plan)

            if not self.config.dry_run:
                pr_data = self._open_pr(plan, branch)
                record.pr_number = pr_data.get("number")
                record.pr_url = pr_data.get("html_url")
                record.state = PRState.DRAFT if self.config.draft else PRState.OPEN
            else:
                logger.info("[dry-run] Would create PR for branch %s", branch)
                record.state = PRState.DRAFT

            record.created_at = datetime.utcnow()
            self.records.append(record)
            logger.info("PR created: %s", record.pr_url or branch)

        except Exception:
            logger.exception("Failed to create PR for plan %s", plan.id)
            raise

        return record

    def create_batch(self, plans: List[MigrationPlan]) -> List[PRRecord]:
        """Create PRs for a batch of migration plans."""
        records: List[PRRecord] = []
        for plan in plans:
            try:
                record = self.create_pr(plan)
                records.append(record)
            except Exception:
                logger.exception("Skipping PR for plan %s", plan.id)
        return records

    def update_target_pr_state(self, target: WaveTarget, record: PRRecord) -> WaveTarget:
        """Update a WaveTarget with PR information."""
        target.pr_url = record.pr_url
        target.pr_state = record.state
        return target

    def get_pr_status(self, record: PRRecord) -> PRState:
        """Query GitHub for the current state of a PR."""
        if not record.pr_number or self.config.dry_run:
            return record.state

        url = f"https://api.github.com/repos/{self.config.repo}/pulls/{record.pr_number}"
        try:
            data = self._github_get(url)
            gh_state = data.get("state", "open")
            merged = data.get("merged", False)
            draft = data.get("draft", False)

            if merged:
                return PRState.MERGED
            if gh_state == "closed":
                return PRState.CLOSED
            if draft:
                return PRState.DRAFT
            return PRState.OPEN
        except Exception:
            logger.warning("Could not fetch PR status for #%d", record.pr_number)
            return record.state

    # ----- git operations --------------------------------------------------

    def _create_branch(self, branch: str) -> None:
        self._git("checkout", self.config.base_branch)
        self._git("pull", "--ff-only")
        self._git("checkout", "-b", branch)

    def _apply_changes(self, plan: MigrationPlan, branch: str) -> None:
        """Apply stack.yaml modifications to the working tree."""
        if not plan.stack_yaml_diff:
            logger.warning("No stack.yaml diff for plan %s; creating marker file", plan.id)
            marker = self.config.work_dir / ".terrforge" / "pending" / f"{plan.id}.json"
            marker.parent.mkdir(parents=True, exist_ok=True)
            marker.write_text(json.dumps({
                "plan_id": plan.id,
                "team": plan.team,
                "stack": plan.stack,
                "version_bumps": [
                    {"component": vb.component, "target": vb.target_version}
                    for vb in plan.version_bumps
                ],
            }, indent=2))
            return

        # Write updated stack.yaml
        stack_path = self.config.work_dir / "stacks" / plan.team / plan.stack / "stack.yaml"
        if stack_path.exists():
            # Apply version bumps to existing file
            try:
                import yaml  # type: ignore[import-untyped]
                import copy
                data = yaml.safe_load(stack_path.read_text())
                modified = copy.deepcopy(data)
                components = modified.setdefault("components", {})
                for vb in plan.version_bumps:
                    comp = components.setdefault(vb.component, {})
                    comp["version"] = vb.target_version
                stack_path.write_text(yaml.dump(modified, default_flow_style=False, sort_keys=False))
            except Exception:
                logger.exception("Failed to apply version bumps to %s", stack_path)
                raise

    def _commit_changes(self, branch: str, plan: MigrationPlan) -> None:
        self._git("add", "--all")
        message = (
            f"lifecycle: upgrade {plan.team}/{plan.stack}\n\n"
            f"Plan ID: {plan.id}\n"
            f"Urgency: {plan.impact_report.urgency.value}\n"
        )
        for vb in plan.version_bumps:
            message += f"  {vb.component}: {vb.current_version} -> {vb.target_version}\n"
        self._git("commit", "-m", message)
        self._git("push", "--set-upstream", "origin", branch)

    def _open_pr(self, plan: MigrationPlan, branch: str) -> Dict[str, Any]:
        """Open a PR via the GitHub API."""
        body = self.body_gen.generate(plan)
        title = f"[Lifecycle] Upgrade {plan.team}/{plan.stack}"
        for vb in plan.version_bumps:
            if vb.is_breaking:
                title += " [BREAKING]"
                break

        payload: Dict[str, Any] = {
            "title": title[:256],
            "body": body,
            "head": branch,
            "base": self.config.base_branch,
            "draft": self.config.draft,
        }

        url = f"https://api.github.com/repos/{self.config.repo}/pulls"
        data = self._github_post(url, payload)

        # Add labels and reviewers
        pr_number = data.get("number")
        if pr_number:
            if self.config.labels:
                labels_url = f"https://api.github.com/repos/{self.config.repo}/issues/{pr_number}/labels"
                self._github_post(labels_url, {"labels": self.config.labels})
            if self.config.reviewers:
                reviewers_url = f"https://api.github.com/repos/{self.config.repo}/pulls/{pr_number}/requested_reviewers"
                self._github_post(reviewers_url, {"reviewers": self.config.reviewers})

        return data

    # ----- helpers ---------------------------------------------------------

    def _branch_name(self, plan: MigrationPlan) -> str:
        safe_team = plan.team.replace("/", "-").replace(" ", "-")
        safe_stack = plan.stack.replace("/", "-").replace(" ", "-")
        return f"{self.config.branch_prefix}{safe_team}/{safe_stack}/{plan.id}"

    def _git(self, *args: str) -> str:
        cmd = ["git", "-C", str(self.config.work_dir)] + list(args)
        try:
            result = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                check=True,
                timeout=60,
            )
            return result.stdout.strip()
        except subprocess.CalledProcessError as exc:
            logger.error("Git command failed: %s\nstderr: %s", cmd, exc.stderr)
            raise
        except subprocess.TimeoutExpired:
            logger.error("Git command timed out: %s", cmd)
            raise

    def _github_post(self, url: str, payload: Dict[str, Any]) -> Dict[str, Any]:
        data = json.dumps(payload).encode()
        req = Request(
            url,
            data=data,
            headers={
                "Authorization": f"Bearer {self.config.github_token}",
                "Accept": "application/vnd.github+json",
                "Content-Type": "application/json",
                "User-Agent": "TerraForge-Lifecycle/1.0",
            },
            method="POST",
        )
        try:
            with urlopen(req, timeout=30) as resp:
                return json.loads(resp.read())
        except (URLError, OSError, json.JSONDecodeError) as exc:
            logger.error("GitHub POST failed (%s): %s", url, exc)
            return {}

    def _github_get(self, url: str) -> Dict[str, Any]:
        req = Request(
            url,
            headers={
                "Authorization": f"Bearer {self.config.github_token}",
                "Accept": "application/vnd.github+json",
                "User-Agent": "TerraForge-Lifecycle/1.0",
            },
        )
        try:
            with urlopen(req, timeout=30) as resp:
                return json.loads(resp.read())
        except (URLError, OSError, json.JSONDecodeError) as exc:
            logger.error("GitHub GET failed (%s): %s", url, exc)
            return {}
