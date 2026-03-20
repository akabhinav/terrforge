"""
TerraForge Lifecycle Plane - Notification System

Supports Slack webhooks, email (SMTP), and GitHub issue creation for
critical lifecycle changes.
"""

from __future__ import annotations

import json
import logging
import smtplib
from dataclasses import dataclass, field
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from typing import Any, Dict, List, Optional
from urllib.request import Request, urlopen
from urllib.error import URLError

from lifecycle.watchtower import Change, NotificationPayload, Severity

logger = logging.getLogger(__name__)


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

@dataclass
class SlackConfig:
    webhook_url: Optional[str] = None
    channel: Optional[str] = None
    username: str = "TerraForge Watchtower"
    icon_emoji: str = ":telescope:"


@dataclass
class EmailConfig:
    smtp_host: str = "localhost"
    smtp_port: int = 587
    smtp_user: Optional[str] = None
    smtp_password: Optional[str] = None
    use_tls: bool = True
    from_address: str = "watchtower@terrforge.local"
    recipients: List[str] = field(default_factory=list)


@dataclass
class GitHubConfig:
    token: Optional[str] = None
    repo: str = ""  # e.g. "org/infra-lifecycle"
    labels: List[str] = field(default_factory=lambda: ["lifecycle", "automated"])
    assignees: List[str] = field(default_factory=list)


@dataclass
class NotifierConfig:
    slack_webhook_url: Optional[str] = None
    slack: SlackConfig = field(default_factory=SlackConfig)
    email: EmailConfig = field(default_factory=EmailConfig)
    github: GitHubConfig = field(default_factory=GitHubConfig)

    def __post_init__(self) -> None:
        # Convenience: top-level slack_webhook_url populates nested config.
        if self.slack_webhook_url and not self.slack.webhook_url:
            self.slack.webhook_url = self.slack_webhook_url


# ---------------------------------------------------------------------------
# Severity → display helpers
# ---------------------------------------------------------------------------

_SEVERITY_EMOJI = {
    Severity.CRITICAL: ":red_circle:",
    Severity.HIGH: ":large_orange_circle:",
    Severity.MEDIUM: ":large_yellow_circle:",
    Severity.LOW: ":large_blue_circle:",
    Severity.INFO: ":white_circle:",
}

_SEVERITY_SUBJECT_PREFIX = {
    Severity.CRITICAL: "[CRITICAL]",
    Severity.HIGH: "[HIGH]",
    Severity.MEDIUM: "[MEDIUM]",
    Severity.LOW: "[LOW]",
    Severity.INFO: "[INFO]",
}


# ---------------------------------------------------------------------------
# Notifier
# ---------------------------------------------------------------------------

class Notifier:
    """Sends lifecycle change alerts via configured channels."""

    def __init__(self, config: NotifierConfig) -> None:
        self.config = config

    # ----- high-level API --------------------------------------------------

    def send_change_alert(self, change: Change) -> None:
        """Send an alert for a single Change through all configured channels."""
        payload = self._change_to_payload(change)

        if self.config.slack.webhook_url:
            self._send_slack(payload)

        if self.config.email.recipients:
            self._send_email(payload)

        if (
            self.config.github.token
            and self.config.github.repo
            and change.severity in (Severity.CRITICAL, Severity.HIGH)
        ):
            self._create_github_issue(payload, change)

    def send_custom(self, payload: NotificationPayload) -> None:
        """Send an arbitrary notification through all configured channels."""
        if self.config.slack.webhook_url:
            self._send_slack(payload)
        if self.config.email.recipients:
            self._send_email(payload)

    # ----- Slack -----------------------------------------------------------

    def _send_slack(self, payload: NotificationPayload) -> None:
        webhook_url = self.config.slack.webhook_url
        if not webhook_url:
            return

        emoji = _SEVERITY_EMOJI.get(payload.severity, "")
        blocks: List[Dict[str, Any]] = [
            {
                "type": "header",
                "text": {"type": "plain_text", "text": payload.title[:150]},
            },
            {
                "type": "section",
                "text": {"type": "mrkdwn", "text": f"{emoji} *{payload.severity.value.upper()}*\n\n{payload.body[:2900]}"},
            },
        ]
        if payload.url:
            blocks.append({
                "type": "section",
                "text": {"type": "mrkdwn", "text": f"<{payload.url}|View details>"},
            })
        if payload.mentions:
            mention_text = " ".join(f"<@{m}>" for m in payload.mentions)
            blocks.append({
                "type": "section",
                "text": {"type": "mrkdwn", "text": f"cc: {mention_text}"},
            })

        slack_payload: Dict[str, Any] = {
            "username": self.config.slack.username,
            "icon_emoji": self.config.slack.icon_emoji,
            "blocks": blocks,
        }
        if self.config.slack.channel:
            slack_payload["channel"] = self.config.slack.channel

        try:
            data = json.dumps(slack_payload).encode()
            req = Request(
                webhook_url,
                data=data,
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urlopen(req, timeout=15) as resp:
                if resp.status != 200:
                    logger.warning("Slack webhook returned status %d", resp.status)
            logger.info("Slack notification sent: %s", payload.title)
        except (URLError, OSError) as exc:
            logger.error("Slack notification failed: %s", exc)

    # ----- Email -----------------------------------------------------------

    def _send_email(self, payload: NotificationPayload) -> None:
        cfg = self.config.email
        if not cfg.recipients:
            return

        prefix = _SEVERITY_SUBJECT_PREFIX.get(payload.severity, "")
        subject = f"{prefix} TerraForge Lifecycle: {payload.title}"

        msg = MIMEMultipart("alternative")
        msg["Subject"] = subject
        msg["From"] = cfg.from_address
        msg["To"] = ", ".join(cfg.recipients)

        # Plain text body
        text_body = f"{payload.title}\n\nSeverity: {payload.severity.value}\n\n{payload.body}"
        if payload.url:
            text_body += f"\n\nDetails: {payload.url}"
        msg.attach(MIMEText(text_body, "plain"))

        # HTML body
        html_body = (
            f"<h2>{payload.title}</h2>"
            f"<p><strong>Severity:</strong> {payload.severity.value.upper()}</p>"
            f"<pre>{payload.body}</pre>"
        )
        if payload.url:
            html_body += f'<p><a href="{payload.url}">View details</a></p>'
        msg.attach(MIMEText(html_body, "html"))

        try:
            with smtplib.SMTP(cfg.smtp_host, cfg.smtp_port) as server:
                if cfg.use_tls:
                    server.starttls()
                if cfg.smtp_user and cfg.smtp_password:
                    server.login(cfg.smtp_user, cfg.smtp_password)
                server.sendmail(cfg.from_address, cfg.recipients, msg.as_string())
            logger.info("Email notification sent to %s", cfg.recipients)
        except (smtplib.SMTPException, OSError) as exc:
            logger.error("Email notification failed: %s", exc)

    # ----- GitHub Issues ---------------------------------------------------

    def _create_github_issue(self, payload: NotificationPayload, change: Change) -> None:
        cfg = self.config.github
        if not cfg.token or not cfg.repo:
            return

        issue_body = (
            f"## {payload.title}\n\n"
            f"**Severity:** {payload.severity.value}\n"
            f"**Source:** {change.source.value}\n\n"
            f"{payload.body}\n"
        )
        if payload.url:
            issue_body += f"\n**Reference:** {payload.url}\n"
        if change.affected_services:
            issue_body += f"\n**Affected services:** {', '.join(change.affected_services)}\n"
        if change.eol_date:
            issue_body += f"\n**EOL date:** {change.eol_date.strftime('%Y-%m-%d')}\n"

        issue_body += "\n---\n*Created automatically by TerraForge Watchtower*"

        issue_data: Dict[str, Any] = {
            "title": f"[Lifecycle] {payload.title}"[:256],
            "body": issue_body,
            "labels": cfg.labels,
        }
        if cfg.assignees:
            issue_data["assignees"] = cfg.assignees

        url = f"https://api.github.com/repos/{cfg.repo}/issues"
        try:
            data = json.dumps(issue_data).encode()
            req = Request(
                url,
                data=data,
                headers={
                    "Authorization": f"Bearer {cfg.token}",
                    "Accept": "application/vnd.github+json",
                    "Content-Type": "application/json",
                    "User-Agent": "TerraForge-Watchtower/1.0",
                },
                method="POST",
            )
            with urlopen(req, timeout=30) as resp:
                resp_data = json.loads(resp.read())
                logger.info("GitHub issue created: %s", resp_data.get("html_url", ""))
        except (URLError, OSError, json.JSONDecodeError) as exc:
            logger.error("GitHub issue creation failed: %s", exc)

    # ----- helpers ---------------------------------------------------------

    @staticmethod
    def _change_to_payload(change: Change) -> NotificationPayload:
        body_lines = [change.description]
        if change.affected_services:
            body_lines.append(f"Services: {', '.join(change.affected_services)}")
        if change.affected_versions:
            body_lines.append(f"Versions: {', '.join(change.affected_versions)}")
        if change.eol_date:
            body_lines.append(f"EOL date: {change.eol_date.strftime('%Y-%m-%d')}")

        return NotificationPayload(
            title=change.title,
            body="\n".join(body_lines),
            severity=change.severity,
            url=change.url,
            metadata={"change_id": change.id, "source": change.source.value},
        )
