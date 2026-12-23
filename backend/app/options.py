"""Route requests to an output format. The model supplies every menu candidate."""

import re


def route(body):
    if body.action:
        return body.action
    text = "".join((body.message or "").split()).rstrip("?!~.")
    if text.startswith(("안배고", "배고프지않")):
        return None
    meal = re.search(
        "먹|식사|아침|점심|저녁|간식|야식|반찬|메뉴|레시피|요리|냉장고|식단|밥|음식|배달|시켜|냉털|끼니|브런치|안주|재고|재료",
        text,
    )
    wants = re.search(
        "추천|뭐|무엇|어떤|만들|고르|해먹|먹기|뽑아|제안|할까|가능|골라|시키|시켜|먹을만|할수있|먹을까|먹고싶|먹을래|먹을지|먹지|뭘|정해|메뉴좀|레시피|비교|해줄래",
        text,
    )
    hungry = re.search(
        "배고파|배고프|출출|점메추|저메추|집에서요리|해먹을|만들어먹|로뭘만들|로뭐만들|로만들수있는|로뭐해",
        text,
    )
    if re.search("보관법|세척법|보관방법|교차오염|해동법|식중독", text):
        return None
    if (hungry or (meal and wants)) and not re.search(
        "얼마썼|먹었|지출|재고조회|장보기목록|먹어도|소비기한|유통기한|식중독", text
    ):
        if re.search("뭐있|뭐가있", text) and not re.search(
            "먹|요리|메뉴|레시피|만들|추천", text
        ):
            return None
        if re.search("배달|시켜|시키", text) and not re.search(
            "배달말고|배달없이|배달빼고", text
        ):
            return "delivery"
        return "cook"
    if re.search(
        "추천|선택|골라|비교|어떻게|할까|뭐하지|어느|어떤|알려줘|방법|고민|살까|뭐가좋|어디부터",
        text,
    ) or (body.message or "").endswith("?"):
        return "advice"
    return None
