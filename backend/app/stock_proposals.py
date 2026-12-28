"""Parse a report into a review card without any write gateway."""

import re
from typing import Literal

from . import food, food_units, harness


class Suggestion(food.Contract):
    kind: Literal["add", "use"]
    name: str
    quantity: float | None
    unit: str
    location: str


class Proposal(food.Contract):
    items: list[Suggestion]


NUMBERS = {"한": 1, "두": 2, "세": 3, "네": 4, "반": 0.5, "½": 0.5}
AMOUNT = re.compile(
    r"([가-힣]+?)(\d{1,6}(?:\.\d{1,3})?|한|두|세|네|반|½)(개|모|팩|알|판|병|캔|봉지|통|단|묶음|마리|장|kg|g|ml|리터|그램)"
)


def quantities(message):
    """Only consume complete lists of known foods. Never infer a partial update."""
    text = "".join(message.split()).rstrip(".。!")
    verb = re.search(r"(샀|구매했|썼|사용했|소진했)(어|어요|다|습니다)?$", text)
    if not verb:
        return None
    kind = "add" if verb[1] in ("샀", "구매했") else "use"
    rows = []
    for part in re.split(
        r"이랑|랑|하고|,|(?<=[개모팩알판병캔지통단음리장gl터램])(?:와|과)",
        text[: verb.start()],
    ):
        match = AMOUNT.fullmatch(part)
        if not match or match[1] not in food_units.DEFAULT:
            return None
        name, num, unit = match.groups()
        value = NUMBERS[num] if num in NUMBERS else float(num)
        if not 0 < value <= 999999 or len(rows) >= 30:
            return None
        rows.append(
            dict(
                kind=kind,
                name=name,
                quantity=value,
                unit=food_units.ALIASES.get(unit, unit),
                location="",
            )
        )
    return preview(rows)


def preview(items):
    return harness.Card(
        type="confirmation",
        message="재료와 수량을 확인해 주세요. 아직 저장하지 않았어요.",
        data={"changes": items},
    )


async def propose(message):
    proposal, usage = await harness.structured(
        message,
        """냉장노트 변경 미리보기만 작성한다. 마지막 발화에 명시된 실제 구매·추가(add), 사용·소진(use)만 처리한다. 질문·가정·예정은 빈 배열. 반 모는 0.5모, 두 개는 2개다. 영어로 말한 식재료명과 보관 장소는 한국어로 적고 loaf는 덩이, fridge는 냉장고로 표기한다. 단위는 개, 모, 팩 등 원문 단위, 수량 불명은 null. 없으면 빈 문자열. name은 식재료명만, location은 보관 장소다.""",
        Proposal,
    )
    items = [x.model_dump() for x in proposal.items if x.name.strip()][:30]
    names = {
        "bread": "빵",
        "milk": "우유",
        "egg": "계란",
        "eggs": "계란",
        "tofu": "두부",
    }
    units = {
        "loaf": "덩이",
        "loaves": "덩이",
        "piece": "개",
        "pieces": "개",
        "pack": "팩",
        "packs": "팩",
    }
    for item in items:
        item["name"] = names.get(item["name"].strip().lower(), item["name"].strip())
        item["unit"] = units.get(item["unit"].strip().lower(), item["unit"].strip())
        if item["name"] == "빵" and re.search(
            r"\bloa(?:f|ves) +of +bread\b", message, re.I
        ):
            item["unit"] = "덩이"
        if item["kind"] == "add":
            item["unit"] = food_units.suggestion(item["name"], item["unit"]) or ""
    if not items:
        return harness.card("chat", "추가하거나 사용한 재료와 양을 알려 주세요."), usage
    return preview(items), usage
