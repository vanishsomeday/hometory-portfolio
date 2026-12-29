"""High-consequence guidance and read-only paths that need more than weekly food totals."""

import re
from datetime import timedelta
from uuid import NAMESPACE_URL, uuid5

from . import food, restock, rotation, spending, stock_proposals
from .bridge import bridge
from .harness import Card, card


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


LAUNDRY_TITLE = "세탁조 관리"


def laundry_question(text):
    return re.search(
        "(빨래|세탁물|수건|옷).*([쉰꿉]내|냄새|퀴퀴|쉰냄새)|쉰내.*빨래",
        "".join(text.split()),
    )


def laundry_guide(indoor=False):
    start = (
        "실내에서 말릴 때는 빨래 사이로 공기가 통하게 널어 주세요. "
        if indoor
        else "세탁이 끝난 뒤 얼마나 있다가 널었나요? 마르는 동안 공기가 잘 통했나요? "
    )
    return guide(
        start
        + "젖은 빨래를 오래 두거나 세탁조에 오염이 쌓이면 냄새가 날 수 있어요. 옷의 표시대로 다시 세탁하고 바로 꺼내 주세요. 냄새가 반복되면 설명서에 따라 통세척도 해 주세요.",
        "LG전자",
        LAUNDRY_TITLE,
        "https://www.lg.com/za/support/product-support/troubleshoot/help-library/cs-CT52009061-20154844923676/",
        "세탁물에서 냄새가 나면 제조사가 권장하는 방법으로 세탁조를 관리합니다.",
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
    if re.search("성에|냉동.*(얼음|서리)|freezer.*(ice|frost)", q) and not re.search(
        "얼음틀|얼음만들", q
    ):
        return guide(
            "서랍을 억지로 당기거나 칼로 얼음을 깨지 마세요. 식품을 다른 냉동 공간으로 옮기고 제품 설명서에 나온 해동 절차를 따라 주세요. 문에 음식물이 끼었는지, 고무 패킹이 들떴는지도 확인해 보세요. 자동 제상 모델인가요? 얼음이 문 쪽에 생겼나요, 안쪽 벽에 생겼나요?",
            "USDA",
            "냉장고와 냉동실의 성에 제거",
            "https://ask.fsis.usda.gov/article/Do-refrigerators-need-defrosting",
            "제품 설명서의 제상 방법을 확인하고 날카로운 물건을 쓰지 않습니다.",
        )
    if re.search("창문.*(물|습기|곰팡이|결로)|유리창.*물방울", q):
        return guide(
            "따뜻하고 습한 공기가 차가운 창에 닿으면 물이 맺혀요. 젖은 창틀은 바로 닦고 샤워나 요리 뒤에는 환기해 주세요. 습도는 가능하면 30~50%로 유지하고, 같은 모서리만 계속 젖는다면 단열과 틈새도 점검해 보세요. 지금 실내 습도가 어느 정도인가요?",
            "EPA",
            "곰팡이와 실내 습기",
            "https://www.epa.gov/mold/brief-guide-mold-moisture-and-your-home",
            "결로가 생긴 곳을 말리고 환기와 단열로 습기를 줄입니다.",
        )
    if laundry_question(q):
        return laundry_guide()
    if re.search("(대파|쪽파).*(보관|소분|버리|냉동)", q):
        return card(
            "chat",
            "이번 주에 쓸 만큼만 따로 빼 두세요. 씻었다면 물기를 잘 닦고 밀폐 용기에 담아 냉장해요. 나머지는 송송 썰어 한 끼 분량씩 얇게 펴서 냉동하세요. 국이나 볶음에 한 봉씩 꺼내 쓰면 편해요.",
        )
    if re.search("(이사|입주|전입신고).*(해야|할일|절차|체크|신고말고)", q):
        return guide(
            "임대차계약서에 확정일자가 있는지 먼저 확인해 보세요. 전기·수도·가스는 이전 요금 정산과 명의 변경 여부를 확인하고, 우편물과 은행·보험·배송지 주소도 바꿔 주세요. 임대차 신고 대상인지는 계약 조건에 따라 관할 주민센터에 확인하세요.",
            "법제처",
            "이사 후 확인 사항",
            "https://www.easylaw.go.kr/CSP/csp1/lifeLawDetail/getLifeLawDetail.do?csmfldClsfSeq=3&csmfldSeq=666&itrfldNo=4&itritmNo=1&itrrlNo=1",
            "이사 후 신고와 임차인 보호 절차를 확인할 수 있습니다.",
        )
    if re.search("(월세|주거비|임대료).*(지원|보조|부담|혜택)|주거급여", q):
        return guide(
            "주거급여와 거주 지역의 월세 지원 공고를 먼저 확인해 보세요. 나이대, 시·군·구, 가구원 수와 대략적인 소득, 무주택 여부, 보증금과 월세가 어떻게 되나요? 정확한 주소는 필요 없어요. 신청 기간과 모집 상태는 현재 확인하지 못했어요. 마이홈의 자가진단과 해당 지자체 최신 공고를 확인해 주세요.",
            "국토교통부",
            "마이홈 주거복지 안내",
            "https://www.myhome.go.kr/",
            "주거복지 지원 제도와 자가진단을 제공합니다.",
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
    if "두부" in q and re.search("먹어도|괜찮|상했|먹을수|안전", q):
        stock = (await food.home(ctx))["stock"]
        lots = [r for r in stock if "두부" in r["name"]]
        details = [
            "구매 "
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
            ("\n".join(details) or "두부 구매 기록을 찾지 못했어요.")
            + "\n기록만으로 먹어도 된다고 판단할 수 없어요. 어떤 두부인지, 포장에 적힌 소비기한과 실제 개봉일, 냉장 보관 여부와 실온에 둔 시간을 알려 주실래요? 보관 상태가 불확실하면 맛을 봐서 확인하지 마세요.",
            "FoodSafety.gov",
            "식품의 안전한 냉장 보관",
            "https://www.foodsafety.gov/keep-food-safe/4-steps-to-food-safety",
            "상하기 쉬운 식품은 신속하게 냉장 보관합니다.",
        )
    if "이번주" in q and re.search(
        "까먹|잊|일정|할일|놓친|미완료|소비기한|확인일|기한|먼저먹", q
    ):
        day = rotation.today()
        end = day + timedelta(days=6 - day.weekday())
        stock = (await food.home(ctx))["stock"]
        due = [
            f"{r['name']} {r['check_date']}"
            for r in stock
            if r.get("quantity", 0) > 0
            and r.get("check_date")
            and day.isoformat() <= r["check_date"] <= end.isoformat()
        ]
        return Card(
            type="checklist",
            message="이번 주 남은 식재료 확인 일정 · "
            + (" / ".join(dict.fromkeys(due))[:800] or "없어요."),
            data={
                "lookup": "week",
                "start": (day - timedelta(days=day.weekday())).isoformat(),
                "end": end.isoformat(),
            },
        )
    if re.search(
        "장보기목록|장보기예보|장보기추천|재구매추천|다시살재료|떨어져가는재료"
        "|(?:장봐|장보|장볼|장보기|마트|냉장고|재료).*(?:뭐|뭘)(?:를|가)?(?:사|살)"
        "|^(?:오늘|지금)?(?:뭐|뭘)(?:를|가)?사야(?:해|돼|할까|하지|하나)?[?？!]*$",
        q,
    ):
        return card("chat", restock.answer(await bridge.call(ctx, "get_restock")))
    if re.search("장봐|장보|장볼|장보기", q) and re.search("뭐있|뭐가있|뭐남|재고", q):
        from .household import snapshot

        data = snapshot(await food.home(ctx), True)
        result = food.direct("재고", data)
        low = list(
            dict.fromkeys(
                s["name"]
                for s in data["stock"]
                if s["quantity"] <= 1
                and s["unit"] in ("개", "모", "팩", "병", "묶음")
                and not any(
                    t is not s and t["name"] == s["name"] for t in data["stock"]
                )
            )
        )
        result.message = (
            result.message[:1650]
            + "\n장보기 후보 · "
            + (
                " / ".join(low[:8]) + " (한 단위 이하)"
                if low
                else "어떤 메뉴를 만들지 알려 주시면 부족한 재료를 확인할게요."
            )
        )
        return result
    return await spending.report(q, ctx)
