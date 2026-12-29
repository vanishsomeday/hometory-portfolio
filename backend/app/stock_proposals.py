"""Validate a read-only preview. The separate confirmation API owns writes."""

from typing import Literal

from . import food, food_units, harness


class Suggestion(food.Contract):
    kind: Literal["add", "use"]
    name: str
    quantity: float | None
    unit: str
    location: str


def preview(suggestions):
    items = []
    for suggestion in suggestions:
        item = suggestion.model_dump()
        n = item["quantity"]
        if (
            not 0 < len(item["name"]) <= 60
            or len(item["unit"]) > 20
            or len(item["location"]) > 30
            or (n is not None and (not 0 < n <= 999999 or round(n, 3) != n))
        ):
            return harness.card("chat", "재료 이름과 수량을 확인해 주세요.")
        if item["kind"] == "add":
            item["unit"] = food_units.suggestion(item["name"], item["unit"]) or ""
        items.append(item)
    if not 1 <= len(items) <= 30:
        return harness.card("chat", "추가하거나 사용한 재료와 양을 알려 주세요.")
    return harness.Card(
        type="confirmation",
        message="재료와 수량을 확인해 주세요. 아직 저장하지 않았어요.",
        data={"changes": items},
    )
