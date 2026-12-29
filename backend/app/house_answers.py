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
    if re.search(
        "먹어도(?:돼|되|괜찮|안전|될)|상했을까|먹으면안될|섭취해도|상한것같", q
    ):
        stock = (await food.home(ctx))["stock"]
        lots = [
            r
            for r in stock
            if r.get("quantity", 0) > 0
            and len(key(r["name"])) > 1
            and key(r["name"]) in key(q)
        ]
        details = [
            r["name"]
            + " · 구매 "
            + str(r.get("purchased_at") or "미기록")
            + " · 개봉 "
            + str(r.get("opened_at") or "미기록")
            + " · "
            + (
                "표시 기한 " + r["expiry_date"]
                if r.get("expiry_type") == "label" and r.get("expiry_date")
                else "표시 기한 미기록"
            )
            for r in lots[:5]
        ]
        return guide(
            ("\n".join(details) or "해당 식품의 구매 기록을 확인하지 못했어요.")
            + "\n기록만으로 먹어도 된다고 판단할 수 없어요. 어떤 식품인지, 포장에 적힌 소비기한과 실제 개봉일, 냉장 보관 여부와 실온에 둔 시간을 알려 주실래요? 보관 상태가 불확실하면 맛을 봐서 확인하지 마세요.",
            "FoodSafety.gov",
            "식품의 안전한 냉장 보관",
            "https://www.foodsafety.gov/keep-food-safe/4-steps-to-food-safety",
            "상하기 쉬운 식품은 신속하게 냉장 보관합니다.",
        )
    if q.rstrip("?!？.") in ("장보기목록", "장보기예보", "장보기추천", "재구매추천"):
        return card("chat", restock.answer(await bridge.call(ctx, "get_restock")))
    return await spending.report(q, ctx)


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
