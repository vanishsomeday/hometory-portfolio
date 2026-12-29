"""Read only the signed-in household's ledger. Chat never confirms a payment."""

import calendar
import re
from collections import Counter
from datetime import date, timedelta

from fastapi import HTTPException

from . import food, profile_store, rotation
from .harness import Card, card

FOOD = r"식비|식사|배달|점심|저녁|아침|간식|커피|카페|밥값|외식"
AMOUNT = r"(?<![\d.,])(\d{1,3}(?:,\d{3})+|\d+)(?:원|₩)"


def draft(q):
    if "영수증" in q and re.search("찍|촬영|올려|보여|사진|등록", q):
        return Card(
            type="receipt",
            state="needs_input",
            message="영수증을 한 장씩 올려 주세요. 품목과 금액을 확인한 뒤 저장할 수 있어요. 휴지나 세제 같은 생활용품은 식재료에서 제외해 주세요.",
        )
    if not re.search(r"지출|가계부|살림지갑|원|₩", q):
        return None
    if not re.search("기록|등록|적어|추가|결제했|원썼", q) or not re.search(
        "지출|가계부|살림지갑|원썼|원결제|원기록|" + FOOD, q
    ):
        return None
    if re.search(
        "취소|말아|말고|하지마|하지않|안했|예정|수정|삭제|어떻게|방법|인가|했나|했어[?？]",
        q,
    ):
        return None
    amounts = re.findall(AMOUNT, q)
    if (
        len(amounts) != 1
        or not 0 < int(amounts[0].replace(",", "")) <= 999999999
        or re.search(r"만(?:원|\d)|천원|달러|어제|지난|그제|\d+일|\d+월", q)
    ):
        return Card(
            type="receipt",
            state="needs_input",
            message="날짜와 실제 결제 금액을 직접 확인해 주세요. 아직 저장하지 않았어요.",
        )
    amount = int(amounts[0].replace(",", ""))
    name = re.search(
        "점심|아침|저녁|간식|배달|교통비|택시|버스|카페|커피|생활용품|식비|외식", q
    )
    label = name[0] if name else "지출"
    return Card(
        type="receipt",
        state="needs_input",
        message=f"오늘 {label} {amount:,}원으로 적어 뒀어요. 아직 저장 전이에요. 상호와 금액을 확인해 주세요.",
        data={
            "expense": {
                "day": rotation.today().isoformat(),
                "name": label,
                "amount": amount,
                "food": bool(re.search(FOOD, q)),
            }
        },
    )


def category(merchant, line):
    text = merchant + " " + line["name"]
    for label, pattern in [
        ("교통", "버스|지하철|택시|교통비"),
        ("카페", "커피|카페|스타벅스"),
        ("과제 재료", "과제|화방"),
        ("생활용품", "세제|휴지|샴푸|생활용품|생필품"),
    ]:
        if re.search(pattern, text):
            return label
    return "식비" if line["food"] else "기타"


def summarize(rows):
    totals = Counter()
    food_sum = delivery = 0
    for row in rows:
        merchant = row.get("merchant") or ""
        for line in row.get("lines") or []:
            amount = line["amount"]
            totals[category(merchant, line)] += amount
            if line["food"]:
                food_sum += amount
                if re.search("배달|배민|쿠팡이츠|요기요", merchant + line["name"]):
                    delivery += amount
    return totals, food_sum, delivery


class WalletBudget(food.Contract):
    as_of: date
    monthly: food.Won | None
    weekly: food.Won | None


def periods(day):
    return {
        "monthly": day.replace(day=1).isoformat(),
        "weekly": (day - timedelta(days=day.weekday())).isoformat(),
    }


async def save_budget(ctx, value):
    dates = periods(rotation.today())
    if periods(value.as_of) != dates:
        raise HTTPException(409, "period_changed")
    saved = {}
    for key, start in dates.items():
        amount = getattr(value, key)
        if amount is not None:
            saved[key] = [start, amount]
    await profile_store.save_wallet(ctx, saved, food.rpc)
    return True


async def current_month(ctx):
    """Read the full month independently of the dashboard's recent 30 entries."""
    end = rotation.today()
    dates = periods(end)
    start, monday = dates["monthly"], dates["weekly"]
    # A week can begin in the previous month. Read both periods in one query.
    entries = await food.rpc(
        ctx[1],
        "expense_period",
        {"first_day": min(start, monday), "last_day": end.isoformat()},
    )
    rows = [row for row in entries if row["day"] >= start]
    totals, _, _ = summarize(rows)
    home = await food.rpc(ctx[1], "food_home")
    stored = home["preferences"].get(profile_store.WALLET, {})
    budgets = {}
    for key, first in dates.items():
        pair = stored.get(key) if isinstance(stored, dict) else None
        if (
            isinstance(pair, list)
            and len(pair) == 2
            and pair[0] == first
            and type(pair[1]) is int
            and 0 <= pair[1] <= 999999999
        ):
            budgets[key] = pair[1]
    return {
        "start": start,
        "end": end,
        "week_start": monday,
        "week_total": sum(
            line["amount"]
            for row in entries
            if row["day"] >= monday
            for line in row["lines"]
        ),
        "budgets": budgets,
        "recent": food.Dashboard(home).wallet(),
        "total": totals.total(),
        "categories": totals.most_common(),
        "expenses": [
            {
                "merchant": row["merchant"],
                "day": row["day"],
                "fixed": row["fixed"],
                "total": sum(line["amount"] for line in row["lines"]),
                "lines": [
                    {"name": line["name"], "amount": line["amount"]}
                    for line in row["lines"]
                ],
            }
            for row in rows
        ],
    }


async def report(q, ctx):
    if not re.search(
        "지출|생활비|돈이|돈을|썼|나갔|결제|사용가능|써도|식비|가계부|얼마씩", q
    ):
        return
    day = rotation.today()

    async def period(start, end):
        return await food.rpc(
            ctx[1],
            "expense_period",
            {"first_day": start.isoformat(), "last_day": end.isoformat()},
        )

    if "월급" in q or "하루에얼마" in q:
        days = re.search(r"(\d{1,2})일", q)
        n = 7 if "일주일" in q else int(days[1]) if days else 0
        if not n:
            return card(
                "budget", "월급날까지 며칠 남았고, 지금 쓸 수 있는 생활비가 얼마인가요?"
            )
        rows = await period(day, day + timedelta(days=n - 1))
        fixed = sum(
            x["amount"]
            for r in rows
            if r["fixed"] and r["day"] > day.isoformat()
            for x in r.get("lines") or []
        )
        balance = re.search(
            r"(?:잔액|남은생활비|남은돈)(?:이|은|는)?(\d{1,3}(?:,\d{3})+|\d+)(만?)원", q
        )
        note = f"앞으로 {n}일 동안 내일부터 예정된 고정 지출은 {fixed:,}원이에요."
        if not balance:
            return card(
                "budget",
                note
                + f" 남은 생활비에서 이 금액을 빼고 {n}일로 나눠요. 남은 생활비를 포함해서 다시 알려 주세요.",
            )
        left = int(balance[1].replace(",", "")) * (10000 if balance[2] else 1) - fixed
        return card(
            "budget",
            note
            + f" 하루에 최대 {max(0, left // n):,}원씩 쓸 수 있어요."
            + (f" 고정비가 {-left:,}원 부족해요." if left < 0 else ""),
        )
    compare = bool(
        re.search("저번달|지난달|전월", q) and re.search("비교|보다|대비|늘|줄", q)
    )
    if not compare and not re.search("오늘|이번달|이달|어제", q):
        return
    if re.search(
        "추천|요리|먹을까|먹지|시킬까|예산설정|기록하지|기록말|기록해|저장해|추가해", q
    ):
        return
    monthly = compare or "이번달" in q or "이달" in q
    end = day - timedelta(days=1) if "어제" in q else day
    start = end.replace(day=1) if monthly else end
    totals, food_sum, delivery = summarize(await period(start, end))
    label = f"{start:%m/%d}~{end:%m/%d}" if monthly else f"{end:%m/%d}"
    if "배달" in q and not compare:
        share = f"{100 * delivery / food_sum:.1f}%" if food_sum else "비율 계산 불가"
        return card(
            "budget",
            f"{label} 식비 {food_sum:,}원 중 배달로 표시된 금액은 {delivery:,}원({share})이에요. 상호나 품목에 배달 표시가 없는 건 빠질 수 있어요. 다음 한 끼는 집에 있는 재료로 골라 볼까요?",
        )
    text = f"{label} 기록된 지출은 총 {totals.total():,}원이에요."
    if totals:
        text += "\n상호·품목 기준 추정 · " + " · ".join(
            f"{k} {v:,}원" for k, v in totals.most_common()
        )
    if compare:
        prev = start - timedelta(days=1)
        last = prev.replace(
            day=min(end.day, calendar.monthrange(prev.year, prev.month)[1])
        )
        old, _, _ = summarize(await period(prev.replace(day=1), last))
        text += f"\n{prev:%m}/01~{last:%m/%d} 합계 {old.total():,}원과 비교하면 {totals.total() - old.total():+,}원이에요."
        text += "\n늘어난 항목 · " + (
            " · ".join(f"{k} +{v:,}원" for k, v in (totals - old).most_common())
            or "없어요"
        )
    return card("budget", text)
