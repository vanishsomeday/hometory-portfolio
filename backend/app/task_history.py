"""Read existing household tasks under the signed-in account's RLS."""

import re
from datetime import datetime
from zoneinfo import ZoneInfo

from . import food, harness, house_answers, rotation


async def tasks(ctx, **filters):
    uid, client = ctx
    response = await client.get(
        "/rest/v1/home_tasks",
        params={
            "select": "title,due_date,completed_at",
            "user_id": f"eq.{uid}",
            **filters,
        },
    )
    response.raise_for_status()
    return response.json()


async def latest(ctx, subject, question):
    term = subject.strip()
    # A planner may return the whole request. Prefer a unique literal subject
    # shared by the two texts over passing a paraphrase to PostgREST.
    if term not in question or " " in term or term == question.strip():
        words = set(re.findall(r"[^\W_]{2,40}", term))
        subjects = [word for word in words if word in question]
        if len(subjects) == 1:
            term = subjects[0]
        else:
            rows = await tasks(
                ctx, completed_at="not.is.null", order="completed_at.desc", limit=100
            )
            return match_completed(rows, question, bounded=True)
    if not re.fullmatch(r"(?:[^\W_]| ){1,40}", term) or term not in question:
        return harness.card(
            "chat", "완료 기록을 찾을 집안일이나 물건의 이름을 알려 주세요."
        )
    rows = await tasks(
        ctx,
        title=f"ilike.*{term}*",
        completed_at="not.is.null",
        order="completed_at.desc",
        limit=100,
    )
    if not rows:
        return harness.card(
            "chat",
            f"‘{term}’에 해당하는 집안일 완료 기록이 없어요. 마지막으로 한 날과 평소 주기를 알려 주시면 다음 날짜를 계산할 수 있어요.",
        )
    return match_completed(rows, question)


def match_completed(rows, question, bounded=False):
    # Rows are newest first. Repeated occurrences of one task are not
    # ambiguity, but two different equally plausible task names are.
    candidates = {}
    for row in rows:
        title = row["title"].strip()
        terms = set(re.findall(r"[^\W_]{2,40}", title))
        overlap = sum(len(word) for word in terms if word in question)
        if overlap or not bounded:
            candidates.setdefault(title, (overlap, row))
    if not candidates:
        return harness.card(
            "chat",
            "최근 완료 기록 100건에서 일치하는 집안일을 찾지 못했어요. 등록한 제목을 알려 주실래요?",
        )
    peak = max(score for score, _ in candidates.values())
    best = [row for score, row in candidates.values() if score == peak]
    if len(best) > 1:
        return harness.card(
            "chat",
            "어떤 집안일의 완료일을 확인할까요? "
            + " · ".join(row["title"][:60] for row in best[:4]),
        )
    return completed_card(best[0])


def completed_card(row):
    day = (
        datetime.fromisoformat(row["completed_at"])
        .astimezone(ZoneInfo("Asia/Seoul"))
        .date()
    )
    return harness.card(
        "chat",
        f"마지막 완료 기록은 {day} · {row['title'][:150]}예요. 오늘 기준 {(rotation.today() - day).days}일 전이에요.",
    )


async def weekly(ctx, stock):
    result = house_answers.weekly_expiry(stock)
    start, end = result.data["start"], result.data["end"]
    rows = await tasks(
        ctx,
        completed_at="is.null",
        due_date=f"lte.{end}",
        order="due_date.asc",
        limit=20,
    )
    bills = await food.rpc(
        ctx[1], "expense_period", {"first_day": start, "last_day": end}
    )
    pending = [f"{r['due_date']} {r['title'][:60]}" for r in rows[:20]]
    fixed = [
        f"{r['day']} {r.get('merchant') or '고정 지출'}"
        for r in bills
        if r.get("fixed")
    ]
    result.message = "\n".join(
        [
            "미완료 집안일(기한 지난 일 포함) · "
            + (" / ".join(pending)[:550] or "등록 내역 없음"),
            "이번 주 고정 지출 기록 · " + (" / ".join(fixed)[:380] or "등록 내역 없음"),
            result.message,
        ]
    )
    return result
