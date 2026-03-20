"""
TerraForge Lifecycle Plane - Rollback System

Reverts stack.yaml changes, creates rollback PRs, applies previous
versions, and notifies stakeholders when a rollback occurs.
"""

from __future__ import annotations

import copy
import json
import logging
import subprocess
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, List, Optional
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import (
    MigrationPlan,
    MigrationStep,
    NotificationPayload,
    PRState,
    Severity,
    VersionBump,
    WaveTarget,
)
from lifecycle.watchtower.notifier import Notifier, NotifierConfig

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

@dataclass
class RollbackConfig:
    """Configuration for the rollback system."""

    github_token: str = ""
    repo: str = ""  # e.g. "org/infra"
    base_branch: str = "main"
    branch_prefix: str = "rollback/"
    work_dir: Path = field(default_factory=lambda: Path("."))
    notifier_config: Optional[NotifierConfig] = None
    auto_merge: bool = False
    dry_run: bool = False


# ---------------------------------------------------------------------------
# Rollback record
# ---------------------------------------------------------------------------

@dataclass
class RollbackRecord:
    """Tracks a rollback operation."""

    original_plan_id: str = ""
    team: str = ""
    stack: str = ""
    reason: str = ""
    rollback_branch: str = ""
    rollback_pr_number: Optional[int] = None
    rollback_pr_url: Optional[str] = None
    state: PRState = PRState.DRAFT
    reverted_bumps: List[VersionBump] = field(default_factory=list)
    created_at: datetime = field(default_factory=datetime.utcnow)
    completed_at: Optional[datetime] = None


# ---------------------------------------------------------------------------
# Rollback Manager
# ---------------------------------------------------------------------------

class RollbackManager:
    """Manages rollback operations for failed lifecycle upgrades."""

    def __init__(self, config: RollbackConfig) -> None:
        self.config = config
        self.notifier = Notifier(config.notifier_config or NotifierConfig())
        self.records: List[RollbackRecord] = []

    # ----- public API ------------------------------------------------------

    def rollback(
        self,
        plan: MigrationPlan,
        reason: str = "Health check failed after upgrade",
    ) -> RollbackRecord:
        """
        Execute a full rollback for a migration plan:
        1. Revert stack.yaml changes
        2. Create a rollback PR
        3. Notify stakeholders
        """
        record = RollbackRecord(
            original_plan_id=plan.id,
            team=plan.team,
            stack=plan.stack,
            reason=reason,
            reverted_bumps=self._invert_bumps(plan.version_bumps),
        )

        branch = self._rollback_branch(plan)
        record.rollback_branch = branch

        try:
            # Create branch and revert changes
            self._create_branch(branch)
            self._revert_stack_yaml(plan)
            self._commit_and_push(branch, plan, reason)

            # Create rollback PR
            if not self.config.dry_run:
                pr_data = self._create_rollback_pr(plan, branch, reason)
                record.rollback_pr_number = pr_data.get("number")
                record.rollback_pr_url = pr_data.get("html_url")
                record.state = PRState.OPEN

                # Auto-merge if configured
                if self.config.auto_merge and record.rollback_pr_number:
                    self._merge_pr(record.rollback_pr_number)
                    record.state = PRState.MERGED
                    record.completed_at = datetime.utcnow()
            else:
                logger.info("[dry-run] Would create rollback PR for branch %s", branch)

            record.created_at = datetime.utcnow()
            self.records.append(record)

            # Notify
            self._send_rollback_notification(plan, record)

            logger.info("Rollback completed: %s", record.rollback_pr_url or branch)

        except Exception:
            logger.exception("Rollback failed for plan %s", plan.id)
            raise

        return record

    def rollback_wave_target(
        self,
        target: WaveTarget,
        reason: str = "Health check failed",
    ) -> Optional[RollbackRecord]:
        """Rollback a specific wave target."""
        if target.migration_plan is None:
            logger.warning("No migration plan attached to target %s/%s", target.team, target.stack)
            return None
        return self.rollback(target.migration_plan, reason)

    def get_rollback_status(self, record: RollbackRecord) -> RollbackRecord:
        """Refresh the state of a rollback PR."""
        if not record.rollback_pr_number or self.config.dry_run:
            return record

        url = f"https://api.github.com/repos/{self.config.repo}/pulls/{record.rollback_pr_number}"
        try:
            data = self._github_get(url)
            merged = data.get("merged", False)
            gh_state = data.get("state", "open")

            if merged:
                record.state = PRState.MERGED
                record.completed_at = datetime.utcnow()
            elif gh_state == "closed":
                record.state = PRState.CLOSED
            else:
                record.state = PRState.OPEN
        except Exception:
            logger.warning("Could not fetch rollback PR status for #%d", record.rollback_pr_number)

        return record

    # ----- git operations --------------------------------------------------

    def _create_branch(self, branch: str) -> None:
        self._git("checkout", self.config.base_branch)
        self._git("pull", "--ff-only")
        self._git("checkout", "-b", branch)

    def _revert_stack_yaml(self, plan: MigrationPlan) -> None:
        """Revert version bumps in stack.yaml to previous versions."""
        stack_path = self.config.work_dir / "stacks" / plan.team / plan.stack / "stack.yaml"
        if not stack_path.exists():
            logger.warning("stack.yaml not found at %s for rollback", stack_path)
            return

        try:
            import yaml  # type: ignore[import-untyped]
            data = yaml.safe_load(stack_path.read_text())
            modified = copy.deepcopy(data)
            components = modified.get("components", {})

            for vb in plan.version_bumps:
                if vb.component in components:
                    components[vb.component]["version"] = vb.current_version

            stack_path.write_text(yaml.dump(modified, default_flow_style=False, sort_keys=False))
            logger.info("Reverted %s to previous versions", stack_path)
        except Exception:
            logger.exception("Failed to revert stack.yaml at %s", stack_path)
            raise

    def _commit_and_push(self, branch: str, plan: MigrationPlan, reason: str) -> None:
        self._git("add", "--all")
        message = (
            f"rollback: revert {plan.team}/{plan.stack} upgrade\n\n"
            f"Original plan: {plan.id}\n"
            f"Reason: {reason}\n\n"
            "Reverted versions:\n"
        )
        for vb in plan.version_bumps:
            message += f"  {vb.component}: {vb.target_version} -> {vb.current_version}\n"
        self._git("commit", "-m", message)
        self._git("push", "--set-upstream", "origin", branch)

    # ----- PR operations ---------------------------------------------------

    def _create_rollback_pr(
        self,
        plan: MigrationPlan,
        branch: str,
        reason: str,
    ) -> Dict[str, Any]:
        title = f"[ROLLBACK] Revert upgrade for {plan.team}/{plan.stack}"
        body = self._generate_rollback_pr_body(plan, reason)

        payload: Dict[str, Any] = {
            "title": title[:256],
            "body": body,
            "head": branch,
            "base": self.config.base_branch,
            "draft": False,
        }

        url = f"https://api.github.com/repos/{self.config.repo}/pulls"
        data = self._github_post(url, payload)

        pr_number = data.get("number")
        if pr_number:
            # Add urgent labels
            labels_url = f"https://api.github.com/repos/{self.config.repo}/issues/{pr_number}/labels"
            self._github_post(labels_url, {"labels": ["rollback", "urgent", "lifecycle"]})

        return data

    def _merge_pr(self, pr_number: int) -> None:
        url = f"https://api.github.com/repos/{self.config.repo}/pulls/{pr_number}/merge"
        self._github_post(url, {"merge_method": "squash"})
        logger.info("Auto-merged rollback PR #%d", pr_number)

    @staticmethod
    def _generate_rollback_pr_body(plan: MigrationPlan, reason: str) -> str:
        lines = [
            "## Rollback",
            "",
            f"**Reason:** {reason}",
            f"**Original plan ID:** {plan.id}",
            f"**Team:** {plan.team}",
            f"**Stack:** {plan.stack}",
            "",
            "### Reverted Versions",
            "",
            "| Component | From (target) | To (previous) |",
            "| --- | --- | --- |",
        ]
        for vb in plan.version_bumps:
            lines.append(f"| {vb.component} | {vb.target_version} | {vb.current_version} |")

        lines.extend([
            "",
            "### Rollback Steps",
            "",
        ])
        for step in plan.rollback_steps:
            lines.append(f"{step.order}. {step.description}")
            if step.command:
                lines.append(f"   ```bash\n   {step.command}\n   ```")

        lines.extend([
            "",
            "---",
            f"*Rollback generated by TerraForge Lifecycle at {datetime.utcnow().strftime('%Y-%m-%d %H:%M UTC')}*",
        ])
        return "\n".join(lines)

    # ----- notifications ---------------------------------------------------

    def _send_rollback_notification(self, plan: MigrationPlan, record: RollbackRecord) -> None:
        payload = NotificationPayload(
            title=f"ROLLBACK: {plan.team}/{plan.stack} upgrade reverted",
            body=(
                f"Reason: {record.reason}\n"
                f"Original plan: {plan.id}\n"
                f"Rollback PR: {record.rollback_pr_url or 'N/A'}\n"
                f"Reverted components: {', '.join(vb.component for vb in record.reverted_bumps)}"
            ),
            severity=Severity.HIGH,
            url=record.rollback_pr_url,
        )
        try:
            self.notifier.send_custom(payload)
        except Exception:
            logger.exception("Failed to send rollback notification")

    # ----- helpers ---------------------------------------------------------

    def _rollback_branch(self, plan: MigrationPlan) -> str:
        safe_team = plan.team.replace("/", "-").replace(" ", "-")
        safe_stack = plan.stack.replace("/", "-").replace(" ", "-")
        ts = datetime.utcnow().strftime("%Y%m%d%H%M")
        return f"{self.config.branch_prefix}{safe_team}/{safe_stack}/{ts}"

    @staticmethod
    def _invert_bumps(bumps: List[VersionBump]) -> List[VersionBump]:
        """Create inverted version bumps (swap current and target)."""
        return [
            VersionBump(
                component=vb.component,
                current_version=vb.target_version,
                target_version=vb.current_version,
                is_breaking=vb.is_breaking,
                notes=f"Rollback from {vb.target_version}",
            )
            for vb in bumps
        ]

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
