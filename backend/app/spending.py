"""Read only the signed-in household's ledger. Chat never confirms a payment."""

import calendar
import re
from collections import Counter
from datetime import date, timedelta
from typing import Literal

from fastapi import HTTPException

from . import food, profile_store, rotation
from .harness import Card, card


class LedgerPeriod(food.Contract):
    unit: Literal["day", "week", "month"]
    offset: int

    def bounds(self, today: date) -> tuple[date, date] | None:
        # Use calendar boundaries in Seoul. Do not silently replace invalid ranges.
        if self.offset > 0:
            return None
        if self.unit == "month":
            year, month = divmod(today.year * 12 + today.month - 1 + self.offset, 12)
            if year < 1:
                return None
            start = date(year, month + 1, 1)
            end = start.replace(day=calendar.monthrange(year, month + 1)[1])
        else:
            width = 7 if self.unit == "week" else 1
            anchor = today.toordinal() - (today.weekday() if self.unit == "week" else 0)
            ordinal = anchor + width * self.offset
            if ordinal < 1:
                return None
            start = date.fromordinal(ordinal)
            end = start + timedelta(days=width - 1)
        return start, min(end, today)


class LedgerRequest(food.Contract):
    operation: Literal["receipt", "draft", "total", "balance", "compare", "allowance"]
    period: LedgerPeriod | None
    days: int | None
    amount_quote: str
    label: str
    food: bool
    delivery: bool

    def amount(self, totals, food_sum, delivery):
        if self.delivery:
            return delivery
        return food_sum if self.food else totals.total()


def quoted_won(message, quote):
    # Validate monetary evidence, never infer a number from the planner's prose.
    amounts = re.findall(
        r"(?<![\d.,+억만천백십-])(?:\d{1,3}(?:,\d{3})+|\d+)\s*만?\s*(?:원|₩)", message
    )
    if amounts != [quote]:
        return None
    raw = "".join(quote[:-1].split()).replace(",", "")
    value = int(raw.rstrip("만")) * (10000 if raw.endswith("만") else 1)
    return value if 0 <= value <= 999999999 else None


def draft(request, message):
    if request.operation == "receipt":
        return Card(
            type="receipt",
            state="needs_input",
            message="영수증을 한 장씩 올려 주세요. 품목과 금액을 확인한 뒤 저장할 수 있어요.",
        )
    amount = quoted_won(message, request.amount_quote)
    # Today's prefill must not override an explicit different date.
    if (
        not amount
        or "만" in request.amount_quote
        or re.search(r"어제|지난|그제|\d+\s*[일월]|\d{4}[-./]\d", message)
    ):
        return Card(
            type="receipt",
            state="needs_input",
            message="영수증이 있으면 등록 버튼으로 사진을 올려 주세요. 날짜와 실제 결제 금액을 직접 확인해 주세요. 아직 저장하지 않았어요.",
        )
    label = (
        request.label
        if 0 < len(request.label) <= 80 and request.label in message
        else "지출"
    )
    return Card(
        type="receipt",
        state="needs_input",
        message=f"오늘 {label} {amount:,}원으로 적어 뒀어요. 아직 저장 전이에요. 상호와 금액을 확인해 주세요.",
        data={
            "expense": {
                "day": rotation.today().isoformat(),
                "name": label,
                "amount": amount,
                "food": request.food,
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


async def report(request, message, ctx):
    mode = request.operation
    if mode in ("receipt", "draft"):
        return draft(request, message)
    day = rotation.today()

    async def period(start, end):
        return await food.rpc(
            ctx[1],
            "expense_period",
            {"first_day": start.isoformat(), "last_day": end.isoformat()},
        )

    if mode == "allowance":
        n = request.days
        if not n or not 1 <= n <= 99:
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
        balance = quoted_won(message, request.amount_quote)
        note = f"앞으로 {n}일 동안 내일부터 예정된 고정 지출은 {fixed:,}원이에요."
        if balance is None:
            return card(
                "budget",
                note
                + f" 남은 생활비에서 이 금액을 빼고 {n}일로 나눠요. 남은 생활비를 포함해서 다시 알려 주세요.",
            )
        left = balance - fixed
        return card(
            "budget",
            note
            + f" 하루에 최대 {max(0, left // n):,}원씩 쓸 수 있어요."
            + (f" 고정비가 {-left:,}원 부족해요." if left < 0 else ""),
        )
    if mode == "balance":
        return card("budget", "예산 잔액은 이번 주 식비만 확인할 수 있어요.")
    target = request.period
    bounds = target.bounds(day) if target else None
    if not bounds:
        return card(
            "budget",
            "어느 날, 어느 주, 어느 달의 지출을 확인할까요? 오늘까지의 기록을 조회할 수 있어요.",
        )
    start, end = bounds
    previous = None
    if mode == "compare":
        previous = LedgerPeriod(unit=target.unit, offset=target.offset - 1).bounds(day)
        if not previous:
            return card("budget", "비교할 이전 기간을 확인할 수 없어요.")
        if target.offset == 0:
            # Compare the same elapsed days when the current period is incomplete.
            first, last = previous
            previous = first, min(last, first + (end - start))

    rows = await period(start, end)
    totals, food_sum, delivery = summarize(rows)
    amount = request.amount(totals, food_sum, delivery)
    label = period_label(start, end)
    if request.delivery:
        share = f"{100 * delivery / food_sum:.1f}%" if food_sum else "비율 계산 불가"
        text = f"{label} 식비 {food_sum:,}원 중 배달로 표시된 금액은 {delivery:,}원({share})이에요. 상호나 품목에 배달 표시가 없는 건 빠질 수 있어요."
        orders = sum(summarize([row])[2] > 0 for row in rows)
        if orders:
            text += f"\n배달 {orders}건의 건당 평균은 {delivery // orders:,}원이에요. 다음 한 끼는 이 금액과 집에서 만드는 재료비를 비교해 보세요."
        else:
            text += "\n배달 주문은 따로 표시해 두세요. 다음 주문 전에 배달료까지 포함한 총액과 집에서 한 끼 만드는 비용을 비교해 보세요."
    elif request.food:
        text = f"{label} 기록된 식비는 총 {amount:,}원이에요."
    else:
        text = f"{label} 기록된 지출은 총 {amount:,}원이에요."
        if totals:
            text += "\n상호·품목 기준 추정 · " + " · ".join(
                f"{k} {v:,}원" for k, v in totals.most_common()
            )
    if previous:
        old, old_food, old_delivery = summarize(await period(*previous))
        before = request.amount(old, old_food, old_delivery)
        text += f"\n{period_label(*previous)} 합계 {before:,}원과 비교하면 {amount - before:+,}원이에요."
        if not (request.food or request.delivery):
            text += "\n늘어난 항목 · " + (
                " · ".join(f"{k} +{v:,}원" for k, v in (totals - old).most_common())
                or "없어요"
            )
    return card("budget", text)


def period_label(start, end):
    return (
        start.isoformat()
        if start == end
        else f"{start.isoformat()} ~ {end.isoformat()}"
    )
