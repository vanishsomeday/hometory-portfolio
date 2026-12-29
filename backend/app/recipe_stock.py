"""Compare typed recipe ingredients against this account's usable inventory."""

import re

from . import harness, memory


# Basic ingredients: https://www.jlba.or.jp/special/varietymeatrecipe/vol1/motsunabe.html
# Home adaptation for one serving with prepared offal.
def motsunabe(stock):
    meat = "소대창" if "소대창" in stock and "소곱창" not in stock else "소곱창"
    return harness.Recipe(
        title="모츠나베",
        minutes=25,
        available=[],
        extra=[
            {"name": name, "amount": amount}
            for name, amount in (
                (meat, "150g"),
                ("양배추", "150g"),
                ("부추", "한 줌"),
                ("마늘", "2쪽"),
                ("다시마 육수", "350ml"),
                ("간장", "1큰술"),
                ("두부", "1/4모"),
            )
        ],
        steps=[
            "양배추와 두부는 한입 크기로, 부추는 4cm 길이로 썰고 마늘은 얇게 저며요.",
            f"손질한 {meat}은 제품 조리법에 따라 완전히 익혀 준비해요.",
            f"냄비에 다시마 육수와 간장, 마늘을 넣고 끓으면 {meat}과 양배추를 넣어요.",
            "중불에서 양배추가 부드러워질 때까지 5~7분 끓이고 두부를 넣어 2분 더 끓여요.",
            "부추를 올리고 한소끔 끓여 마무리해요.",
        ],
    )


def lookup(dish, data, profile):
    if dish != "모츠나베":
        return None
    recipe = motsunabe(stock_names(data["stock"]))
    prefs = data["preferences"]
    if (
        prefs.get("avoid", "").strip()
        or prefs.get("tools", "").strip()
        or profile.get("고기") == "기피"
        or profile.get("채식") == "선호"
        or profile.get("비건") == "선호"
        or not memory.compatible(recipe.for_client(), profile)
    ):
        return None
    return recipe


def stock_names(stock):
    return {
        key(s["name"])
        for s in stock
        if s["quantity"] > 0 and s.get("days_left", 0) >= 0
    }


def key(name):
    name = re.sub(r"\s+", "", name.casefold())
    name = re.sub(r"\d+(?:\.\d+)?(?:kg|g|ml|l|그램|리터)$", "", name)
    return "계란" if name == "달걀" else name


def classify(recipe, stock):
    available, extra = [], []
    for ingredient in recipe.available + recipe.extra:
        name = key(ingredient.name)
        owned = name in stock or (
            name == "간장" and bool(stock & {"진간장", "양조간장"})
        )
        (available if owned else extra).append(ingredient)
    return recipe.model_copy(update={"available": available, "extra": extra})


def checked(menu, stock, dish, reference):
    recipes = [menu.first, menu.second]
    if menu.more:
        recipes.extend([menu.more.first, menu.more.second])
    if reference:
        # Keep the requested reference first, with a distinct model-generated alternative.
        alternatives = [r for r in recipes if "모츠나베" not in key(r.title)]
        recipes = [reference, *alternatives[:1]]
    elif dish:
        recipes.sort(key=lambda r: key(dish) not in key(r.title))
        if dish == "모츠나베" and dish not in key(recipes[0].title):
            return harness.card(
                "chat",
                "저장된 조건에 맞는 모츠나베를 찾지 못했어요. 두부전골로 바꿔 볼까요?",
            )
    names = stock_names(stock)
    recipes = [classify(r, names) for r in recipes]
    for recipe in recipes:
        if key(recipe.title).endswith("모츠나베") and not any(
            key(item.name).endswith(word) and any(word in step for step in recipe.steps)
            for word in ("곱창", "대창", "소내장")
            for item in recipe.available + recipe.extra
        ):
            return harness.card(
                "chat",
                "모츠나베의 주재료인 곱창이나 대창을 포함해 조건에 맞는 레시피를 찾지 못했어요. 두부전골로 바꿔 볼까요?",
            )
    if len(recipes) == 1:
        return harness.Card(
            type="recipe",
            message=summary(recipes[0]),
            data={"recipe": recipes[0].for_client()},
        )
    card = harness.recipe_choices(recipes)
    if dish:
        card.message = summary(recipes[0])
    return card


def summary(recipe):
    missing = list(dict.fromkeys(i.name for i in recipe.extra))
    if not missing:
        return f"{recipe.title}에 필요한 재료가 냉장노트에 모두 있어요. 분량을 확인해 주세요."
    return (
        f"냉장노트에 있는 재료만으로는 {recipe.title} 조리가 어려워요.\n더 필요한 재료 · "
        + ", ".join(missing[:6])[:550]
        + (f" 외 {len(missing) - 6}개" if len(missing) > 6 else "")
    )
