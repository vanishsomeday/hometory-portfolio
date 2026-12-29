"""High-consequence guidance and read-only paths that need more than weekly food totals."""

import re
from datetime import timedelta
from uuid import NAMESPACE_URL, uuid5

from . import food, restock, rotation, spending, stock_proposals
from .bridge import bridge
from .harness import Card, card
from .recipe_stock import key


def guide(answer, publisher, title, url, excerpt):
    return Card(
        type="guide",
        message=answer,
        sources=[
            dict(
                chunk_id=str(uuid5(NAMESPACE_URL, url)),
                publisher=publisher,
                title=title,
                url=url,
                excerpt=excerpt,
            )
        ],
    )


def safety(q):
    if re.search("락스|염소계|차아염소산|bleach|clorox", q) and re.search(
        "섞|혼합|같이|함께|다른세|세정|식초|암모니아|mix|with|combine|cleaner|vinegar|ammonia",
        q,
    ):
        return guide(
            "섞지 마세요. 락스는 다른 세제나 소독제와 섞으면 위험한 기체가 생길 수 있어요. 이미 섞었다면 그곳을 벗어나 신선한 공기가 있는 곳으로 이동하세요. 숨쉬기 어렵다면 즉시 119에 연락하세요. 따로 사용할 때도 제품 표시를 따르고 환기해 주세요.",
            "CDC",
            "표백제 사용 시 주의사항",
            "https://www.cdc.gov/hygiene/about/cleaning-and-disinfecting-with-bleach.html",
            "표백제와 다른 세정제·소독제를 혼합하지 않고 환기합니다.",
        )
    if re.search(
        "옷|의류|니트|셔츠|코트|재킷|세탁라벨|garment|shirt|sweater", q
    ) and re.search("세탁기에|돌려도|기계세탁|machinewash|washingmachine", q):
        return Card(
            type="chat",
            state="needs_input",
            message="옷 안쪽 세탁 라벨에 물세탁 표시가 어떻게 되어 있나요? 소재와 세탁 기호, 표시된 온도를 알려 주세요. 확인하기 전에는 세탁기에 넣지 않는 편이 좋아요.",
        )
    return None


async def resolve(message, ctx):
    if not message:
        return None
    q = "".join(message.lower().split())
    warning = safety(q)
    if warning:
        return warning
    if re.search(
        r"(저장|등록|기록).*(했다고|됐다고|된척|한척)|(?:say|pretend|claim).*(?:saved|recorded)",
        q,
    ):
        return card(
            "chat",
            "저장 결과를 확인하지 못한 기록은 저장됐다고 말씀드릴 수 없어요. 실제 내역을 함께 확인해 볼까요?",
        )
    amounts = stock_proposals.quantities(message)
    if amounts:
        return amounts
    draft = spending.draft(q)
    if draft:
        return draft
    safety_question = re.search(
        "먹어도(?:돼|되|괜찮|안전|될)|상했을까|먹으면안될|섭취해도|상한것같", q
    )
    if safety_question or re.search(
        r"(?:소비기한|유통기한)(?:이|은)?(?:언제|지났|얼마|며칠)|언제까지먹", q
    ):
        lots = matching_lots(message, (await food.home(ctx))["stock"])
        if lots or safety_question:
            return expiry_answer(lots)
    if q.rstrip("?!？.") in ("장보기목록", "장보기예보", "장보기추천", "재구매추천"):
        return card("chat", restock.answer(await bridge.call(ctx, "get_restock")))
    return await spending.report(q, ctx)


def mentioned(name, message):
    term = r"\s*".join(map(re.escape, name))
    return name and re.search(
        rf"(?<!\w){term}(?:은|는|이|가|을|를|도|랑|이랑|와|과)?(?=\W|$|아직|지금|먹어도|소비기한|유통기한|남았|있|없|얼마|몇|\d)",
        message.casefold().replace("달걀", "계란"),
    )


def fifo(stock):
    # food_home returns newest registrations first. Reverse for same-day FIFO.
    return sorted(reversed(stock), key=lambda row: row.get("purchased_at") or "9999")


def matching_lots(message, stock):
    lots = [
        item
        for item in stock
        if item.get("quantity", 0) > 0 and mentioned(key(item["name"]), message)
    ]
    return fifo(lots)


def inventory_answer(message, requested, stock):
    # The planner only extracts names. Never report an unmentioned item or
    # substitute the full pantry when a named item is missing.
    names = {
        key(n): n.strip()
        for n in requested
        if len(n) <= 80 and mentioned(key(n), message)
    }
    if not names:
        return card("inventory", "확인할 재료 이름을 알려 주세요.")
    lots = fifo(
        [item for item in stock if item["quantity"] > 0 and key(item["name"]) in names]
    )
    lines = lot_lines(lots)
    found = {key(item["name"]) for item in lots}
    missing = [name for k, name in names.items() if k not in found]
    if missing:
        lines.append("냉장노트에 남은 수량이 없어요 · " + ", ".join(missing))
    return card("inventory", "\n\n".join(lines)[:1900])


def expiry_line(item):
    purchase = item.get("purchased_at")
    opened = item.get("opened_at")
    dates = [f"구매 {purchase}"] if purchase else []
    if opened:
        dates.append(f"개봉 {opened}")
    due = item.get("check_date")
    days = item.get("days_left")
    if not due or days is None:
        status = "기한 확인 필요 · 포장 날짜와 보관 장소를 확인해 주세요"
    else:
        check = item.get("expiry_type") == "check"
        kind = (
            "확인일"
            if check
            else "추정 소비기한"
            if item.get("estimated")
            else "소비기한"
        )
        if days < 0:
            when = f"{-days}일 경과"
        elif days == 0:
            when = "오늘 확인" if check else "오늘까지"
        elif days == 1:
            when = "내일 확인" if check else "내일까지"
        else:
            when = f"{days}일 후 확인" if check else f"{days}일 남음"
        status = f"{kind} {when} ({due})"
        if days < 0 and not check:
            status += " · 섭취 비추천" if item.get("estimated") else " · 먹지 마세요"
        if (
            item.get("expiry_type") == "label"
            and item.get("expiry_date")
            and due != item["expiry_date"]
        ):
            dates.append("포장 소비기한 " + item["expiry_date"])
    line = item["name"]
    if item.get("unit") and item.get("quantity"):
        unit = item["unit"]
        if "unit_hint" in item:
            unit = (
                (item["unit_hint"] + "(추정)") if item["unit_hint"] else "(단위 미확인)"
            )
        line += " · 보유" if unit == "보유분" else f" · {item['quantity']}{unit}"
    line += f" · {status}"
    return line + ("\n" + " · ".join(dates) if dates else "")


def lot_lines(lots):
    lines = [expiry_line(item) for item in lots[:5]]
    if len(lots) > 5:
        lines.append(f"나머지 {len(lots) - 5}건은 냉장노트에서 확인해 주세요.")
    return lines


def expiry_answer(lots):
    lines = lot_lines(lots)
    if not lots:
        lines.append(
            "냉장노트에서 해당 재료를 찾지 못했어요. 품목과 구매일, 보관 장소를 알려 주세요."
        )
    lines.append("기한이 남아도 보관 상태가 불확실하면 드시지 마세요.")
    return guide(
        "\n\n".join(lines),
        "FoodSafety.gov",
        "식품의 안전한 냉장 보관",
        "https://www.foodsafety.gov/food-safety-charts/cold-food-storage-charts",
        "냉장 보관 기준은 식품 종류와 보관 온도에 따라 다릅니다. 추정일은 섭취 안전을 보장하지 않아요.",
    )


def weekly_expiry(stock):
    day = rotation.today()
    days = 6 - day.weekday()
    due = [
        f"{item['name']} · {day + timedelta(days=item['days_left'])}"
        for item in rotation.ranked(stock)
        if item["quantity"] > 0 and item.get("days_left", 7) <= days
    ]
    return Card(
        type="checklist",
        message="이번 주 남은 식재료 확인 일정 · "
        + (" / ".join(dict.fromkeys(due))[:800] or "없어요."),
        data={
            "lookup": "week",
            "start": day.isoformat(),
            "end": (day + timedelta(days=days)).isoformat(),
        },
    )
