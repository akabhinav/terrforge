"""
TerraForge Lifecycle Plane - Watchtower Runner

Orchestrates all scrapers, collects changes, updates lifecycle manifests,
and notifies the analyzer of newly detected changes.  Designed to be
invoked from cron or a CI scheduler.
"""

from __future__ import annotations

import argparse
import json
import logging
import sys
from dataclasses import asdict
from datetime import datetime
from pathlib import Path
from typing import Dict, List, Optional, Sequence

from lifecycle.watchtower import Change, ChangeSource, Severity
from lifecycle.watchtower.notifier import Notifier, NotifierConfig
from lifecycle.watchtower.scrapers.aws_changelog import AWSChangelogScraper
from lifecycle.watchtower.scrapers.endoflife_api import EndOfLifeAPIScraper
from lifecycle.watchtower.scrapers.provider_releases import ProviderReleaseScraper
from lifecycle.watchtower.scrapers.tf_releases import TerraformReleaseScraper

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Manifest helpers
# ---------------------------------------------------------------------------

class ManifestStore:
    """Thin persistence layer for lifecycle manifests (JSON on disk)."""

    def __init__(self, manifest_dir: Path) -> None:
        self.manifest_dir = manifest_dir
        self.manifest_dir.mkdir(parents=True, exist_ok=True)

    @property
    def _changes_file(self) -> Path:
        return self.manifest_dir / "changes.json"

    def load_known_ids(self) -> set[str]:
        """Return the set of change IDs already recorded."""
        if not self._changes_file.exists():
            return set()
        try:
            data = json.loads(self._changes_file.read_text())
            return {c["id"] for c in data}
        except (json.JSONDecodeError, KeyError):
            logger.warning("Corrupted changes manifest; starting fresh")
            return set()

    def append_changes(self, changes: Sequence[Change]) -> None:
        """Persist new changes to the manifest file."""
        existing: list[dict] = []
        if self._changes_file.exists():
            try:
                existing = json.loads(self._changes_file.read_text())
            except json.JSONDecodeError:
                existing = []

        for change in changes:
            record = asdict(change)
            # Serialize datetimes to ISO strings for JSON compat.
            for key in ("published", "eol_date"):
                val = record.get(key)
                if isinstance(val, datetime):
                    record[key] = val.isoformat()
            existing.append(record)

        self._changes_file.write_text(json.dumps(existing, indent=2, default=str))
        logger.info("Manifest updated with %d new change(s)", len(changes))


# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

class WatchtowerRunner:
    """Main orchestrator for the Watchtower subsystem."""

    def __init__(
        self,
        manifest_dir: Path,
        notifier_config: Optional[NotifierConfig] = None,
        github_token: Optional[str] = None,
    ) -> None:
        self.store = ManifestStore(manifest_dir)
        self.notifier = Notifier(notifier_config or NotifierConfig())
        self.github_token = github_token

        # Instantiate all scrapers
        self.scrapers = [
            AWSChangelogScraper(),
            TerraformReleaseScraper(github_token=self.github_token),
            ProviderReleaseScraper(github_token=self.github_token),
            EndOfLifeAPIScraper(),
        ]

    # ----- core loop -------------------------------------------------------

    def run(self) -> List[Change]:
        """Execute a full scraping cycle and return *new* changes only."""
        logger.info("Watchtower run started at %s", datetime.utcnow().isoformat())
        known_ids = self.store.load_known_ids()
        all_changes: List[Change] = []

        for scraper in self.scrapers:
            name = type(scraper).__name__
            try:
                logger.info("Running scraper: %s", name)
                changes = scraper.scrape()
                logger.info("Scraper %s returned %d change(s)", name, len(changes))
                all_changes.extend(changes)
            except Exception:
                logger.exception("Scraper %s failed", name)

        # Deduplicate against already-known changes
        new_changes = [c for c in all_changes if c.id not in known_ids]
        if not new_changes:
            logger.info("No new changes detected")
            return []

        logger.info("Detected %d new change(s)", len(new_changes))

        # Persist
        self.store.append_changes(new_changes)

        # Notify
        self._notify(new_changes)

        return new_changes

    # ----- notifications ---------------------------------------------------

    def _notify(self, changes: Sequence[Change]) -> None:
        """Send notifications for high-severity or EOL changes."""
        for change in changes:
            if change.severity in (Severity.CRITICAL, Severity.HIGH) or change.is_eol:
                try:
                    self.notifier.send_change_alert(change)
                except Exception:
                    logger.exception("Failed to send notification for change %s", change.id)


# ---------------------------------------------------------------------------
# CLI entry point
# ---------------------------------------------------------------------------

def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="watchtower",
        description="TerraForge Watchtower - infrastructure lifecycle monitor",
    )
    parser.add_argument(
        "--manifest-dir",
        type=Path,
        default=Path(".terrforge/lifecycle"),
        help="Directory for lifecycle manifests (default: .terrforge/lifecycle)",
    )
    parser.add_argument(
        "--github-token",
        type=str,
        default=None,
        help="GitHub personal access token for API calls",
    )
    parser.add_argument(
        "--slack-webhook",
        type=str,
        default=None,
        help="Slack incoming-webhook URL for notifications",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Enable debug logging",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Scrape but do not persist or notify",
    )
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )

    notifier_cfg = NotifierConfig(slack_webhook_url=args.slack_webhook)

    runner = WatchtowerRunner(
        manifest_dir=args.manifest_dir,
        notifier_config=notifier_cfg,
        github_token=args.github_token,
    )

    if args.dry_run:
        logger.info("Dry-run mode: scraping without persistence")
        known = runner.store.load_known_ids()
        all_changes: List[Change] = []
        for scraper in runner.scrapers:
            try:
                all_changes.extend(scraper.scrape())
            except Exception:
                logger.exception("Scraper %s failed", type(scraper).__name__)
        new = [c for c in all_changes if c.id not in known]
        for c in new:
            print(f"[{c.source.value}] {c.title} (severity={c.severity.value})")
        print(f"\n{len(new)} new change(s) detected")
        return 0

    new_changes = runner.run()
    print(f"Watchtower finished: {len(new_changes)} new change(s) detected")
    return 0


if __name__ == "__main__":
    sys.exit(main())
