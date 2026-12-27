"""Local reminder estimates, never manufacturer use-by dates."""

from datetime import date, datetime, timedelta
from zoneinfo import ZoneInfo

# Lower ends of FoodSafety.gov cold-storage intervals at <=4 C.
COLD_DAYS = {
    "계란": 21,
    "달걀": 21,
    "생계란": 21,
    "생달걀": 21,
    "생닭": 1,
    "생닭고기": 1,
    "다진 쇠고기": 1,
    "다진 소고기": 1,
    "다진 돼지고기": 1,
}


def today():
    return datetime.now(ZoneInfo("Asia/Seoul")).date()


def dated(item, day):
    label = item.get("expiry_date")
    start = item.get("purchased_at")
    opened = item.get("opened_at")
    estimate = None
    if item.get("location") in ("냉장고", "냉장", "냉장실"):
        days = COLD_DAYS.get(item["name"])
        if days and start and not opened and not label:
            estimate = date.fromisoformat(start) + timedelta(days=days)
        # OSU Extension: opened plain tofu, refrigerated in clean fresh water.
        if item["name"] == "두부" and opened:
            estimate = date.fromisoformat(opened) + timedelta(days=3)
    dates = [d for d in (date.fromisoformat(label) if label else None, estimate) if d]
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
