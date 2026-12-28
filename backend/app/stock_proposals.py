"""Parse a report into a review card without any write gateway."""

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


async def propose(message):
    proposal, usage = await harness.structured(
        message,
        """냉장노트 변경 미리보기만 작성한다. 마지막 발화에 명시된 실제 구매·추가(add), 사용·소진(use)만 처리한다. 질문·가정·예정은 빈 배열. 단위는 개, 모, 팩 등 원문 단위, 수량 불명은 null. 없으면 빈 문자열. name은 식재료명만, location은 보관 장소다.""",
        Proposal,
    )
    items = [x.model_dump() for x in proposal.items if x.name.strip()][:30]
    for item in items:
        if item["kind"] == "add":
            item["unit"] = food_units.suggestion(item["name"], item["unit"]) or ""
    if not items:
        return harness.card("chat", "추가하거나 사용한 재료와 양을 알려 주세요."), usage
    return harness.Card(
        type="confirmation",
        message="재료와 수량을 확인해 주세요. 아직 저장하지 않았어요.",
        data={"changes": items},
    ), usage
