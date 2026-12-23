"""Contextual choices are read-only; choosing a prepared result needs no second model call."""

import re

from .harness import Recipe, recipe_choices

# Local shortcuts only cover unrestricted questions. Free-form constraints go to the model.
BASIC = {
    "오늘뭐먹지",
    "밥뭐먹지",
    "뭐먹지",
    "배고파",
    "저녁뭐먹지",
    "오늘저녁뭐먹지",
    "집에서요리",
    "메뉴추천",
    "냉장고재료로뭐먹지",
}
DISHES = (
    (
        "두부 달걀 덮밥",
        12,
        ("두부", "계란", "즉석밥", "간장"),
        "밥을 데우고 두부를 잘게 썰어요.",
        "물과 간장에 두부를 끓이고 푼 달걀을 넣어 완전히 익혀요.",
        "따뜻한 밥 위에 얹어요.",
    ),
    (
        "간장 비빔소면",
        10,
        ("소면", "간장"),
        "냄비에 물을 끓여요.",
        "소면을 포장에 적힌 시간만큼 삶고 찬물에 헹궈요.",
        "물기를 털고 간장을 조금씩 넣어 비벼요.",
    ),
    (
        "두부 달걀찜",
        15,
        ("두부", "계란", "간장"),
        "두부를 으깨고 달걀을 풀어요.",
        "물과 간장을 섞어 내열 그릇에 담아요.",
        "김이 오른 찜기에 넣고 가운데까지 완전히 익혀요.",
    ),
    (
        "달걀 온국수",
        15,
        ("소면", "계란", "간장"),
        "소면을 삶아 헹군 뒤 그릇에 담아요.",
        "물을 끓여 간장으로 간하고 푼 달걀을 완전히 익혀요.",
        "면 위에 뜨거운 국물을 부어요.",
    ),
    (
        "두부 간장조림",
        12,
        ("두부", "간장"),
        "두부를 도톰하게 썰어요.",
        "냄비에 물과 간장을 넣고 두부를 조려요.",
        "두부에 양념을 끼얹어 마무리해요.",
    ),
    (
        "달걀죽",
        15,
        ("즉석밥", "계란"),
        "냄비에 밥과 물을 넣어요.",
        "밥알이 부드러워질 때까지 저어 가며 끓여요.",
        "달걀을 풀어 넣고 완전히 익혀요.",
    ),
)


def route(body):
    if body.action:
        return body.action
    text = "".join((body.message or "").split()).rstrip("?!~.")
    if text in BASIC:
        return "cook"
    if text.startswith(("안배고", "배고프지않")):
        return None
    meal = re.search(
        "먹|해먹|해묵|식사|아침|점심|저녁|간식|야식|반찬|메뉴|레시피|요리|냉장고|식재료|식단|밥|두부|계란|달걀|소면|음식|배달|시켜",
        text,
    )
    wants = re.search(
        "추천|뭐|무엇|어떤|만들|고르|해먹|할까|가능|골라|시키|시켜|먹을만|할수있|레시피|비교|해줄래",
        text,
    )
    if (
        meal
        and wants
        and text not in ("냉장고에뭐있어", "집에뭐있어")
        and not re.search("얼마|먹었|지출|재고조회|뭐있|뭐가있|사야|장보기목록", text)
    ):
        return (
            "delivery"
            if re.search("배달|시켜|시키", text)
            and not re.search("배달말고|배달없이|배달빼고", text)
            else "cook"
        )
    if re.search(
        "추천|선택|골라|비교|어떻게|할까|뭐하지|어느|어떤|알려줘|방법|고민|살까|뭐가좋|어디부터",
        text,
    ) or (body.message or "").endswith("?"):
        return "advice"
    return None


def pantry(body, data):
    text = "".join((body.message or "").split()).rstrip("?!~.")
    if body.action != "cook" and text not in BASIC:
        return None
    if any(data["preferences"].get(k) for k in ("likes", "avoid", "tools")):
        return None
    stock = {
        s["name"].split("(")[0].strip().replace("달걀", "계란")
        for s in data["stock"]
        if s["quantity"] > 0
    }
    matches = [
        Recipe(
            title=name,
            minutes=minutes,
            available=list(needs),
            extra=[],
            prepare=prep,
            cook=cook,
            finish=finish,
        )
        for name, minutes, needs, prep, cook, finish in DISHES
        if set(needs) <= stock
    ]
    if len(matches) < 2:
        return None
    return recipe_choices(matches[: 4 if len(matches) >= 4 else 2])
