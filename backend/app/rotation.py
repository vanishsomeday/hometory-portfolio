"""Local reminder estimates, never manufacturer use-by dates."""

from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

from .food_units import plain_name

# Same conservative reminders as the web and iOS receipt forms. Never a label.
COLD_DAYS = {
    "계란": 21,
    "달걀": 21,
    "생계란": 21,
    "생달걀": 21,
    "생닭": 1,
    "생닭고기": 1,
    "다진쇠고기": 1,
    "다진소고기": 1,
    "다진돼지고기": 1,
    "닭가슴살": 1,
    "소고기": 3,
    "돼지고기": 3,
    "삶은계란": 7,
    "삶은달걀": 7,
    "두부": 3,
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
    if (item.get("location") or "").strip() in ("냉장고", "냉장", "냉장실"):
        name = plain_name(item["name"])
        days = COLD_DAYS.get(name)
        # Manual stock additions use the registration date as purchased_at.
        # Opening must never push an earlier reminder or package date back.
        if days and purchase and (not stored or kind == "estimate"):
            estimate = purchase + timedelta(days=days)
        if name == "두부" and opened:
            after_open = date.fromisoformat(opened) + timedelta(days=days)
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
