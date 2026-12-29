"""Local reminder estimates, never manufacturer use-by dates."""

import json
from datetime import date, datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from .food_units import plain_name

# The receipt preview and read-side checks consume the same reference data.
RULES = {
    (location, plain_name(name)): rule
    for group in json.loads(
        (Path(__file__).parent / "web/storage.json").read_text(encoding="utf-8")
    )
    for location in group["locations"]
    for rule in group["rules"]
    for name in rule["names"]
}


def today():
    return datetime.now(ZoneInfo("Asia/Seoul")).date()


def dated(item, day):
    label = item.get("expiry_date")
    start = item.get("purchased_at")
    opened = item.get("opened_at")
    kind = item.get("expiry_type")
    stored = date.fromisoformat(label) if label else None
    purchase = date.fromisoformat(start) if start else None
    estimate = None
    rule = RULES.get(
        ((item.get("location") or "").strip(), plain_name(item["name"])), {}
    )
    # Never extend a saved reminder and never replace a printed date.
    if purchase and "purchase" in rule and (not stored or kind == "estimate"):
        estimate = purchase + timedelta(days=rule["purchase"])
    if opened and "opened" in rule:
        after_open = date.fromisoformat(opened) + timedelta(days=rule["opened"])
        estimate = min(estimate, after_open) if estimate else after_open
    # Older receipts counted from entry day. A zero-day check belongs to
    # purchase day. An impossible model interval has no recoverable duration.
    if (
        purchase
        and stored
        and (
            kind == "check"
            or (kind == "estimate" and not estimate and (stored - purchase).days > 365)
        )
    ):
        item = item | {"expiry_type": "check"}
        stored = min(stored, purchase)
    dates = [d for d in (stored, estimate) if d]
    if not dates:
        return item
    due = min(dates)
    return item | {
        "days_left": (due - day).days,
        "check_date": due.isoformat(),
        "estimated": due.isoformat() != label
        or item.get("expiry_type") in ("estimate", "check"),
    }


def ranked(stock):
    return sorted(
        (s for s in stock if s.get("days_left", 0) >= 0),
        key=lambda s: s.get("days_left", float("inf")),
    )


def priority(stock):
    if not stock or "days_left" not in stock[0]:
        return []
    earliest = stock[0]["days_left"]
    names = []
    for item in stock:
        if item.get("days_left") == earliest:
            names.append(item["name"])
            if len(names) == 4:
                break
    return names
