"""Scale the authenticated thread's recipe without asking for another recipe."""

import re
from fractions import Fraction

from . import food, harness, recipe_stock

SERVINGS = re.compile(r"(?<![.\d/-])([1-9]\d?)\s*인(?:분|용)")
QUANTITY = re.compile(
    r"(?<![\d./])(?P<number>\d+\s+\d+/\d+|\d+/\d+|\d+(?:\.\d+)?)"
    r"(?=\s*(?:큰술|작은술|티스푼|스푼|밀리리터|킬로그램|그램|리터|컵|개|장|쪽|알|대|줌|모|근|마리|통|봉|팩|꼬집|인분|조각|kg|mg|ml|g|l)(?![a-z]))",
    re.I,
)


def servings(text):
    matches = SERVINGS.findall(text or "")
    return int(matches[-1]) if matches else 1


def adjust(text, ratio):
    def replace(match):
        try:
            value = sum(Fraction(part) for part in match["number"].split()) * ratio
        except (ValueError, ZeroDivisionError):
            return match[0]
        return str(value)

    return QUANTITY.sub(replace, text)


async def resize(body, thread, ctx):
    if not thread or not body.history or body.history[-1].kind != "recipe":
        return None
    # A quantity by itself is an edit. Leave new dishes or other changes to the planner.
    match = re.fullmatch(
        r"([1-9]\d?)\s*인(?:분|용)(?:으로|만)?[.!?\s]*", (body.message or "").strip()
    )
    if not match:
        return None
    rows = await food.rpc(ctx[1], "web_turns", {"p_thread": str(thread)})
    if not rows or rows[0]["question"] != body.history[-1].question:
        return None
    last = rows[0]
    data = last["card"].get("data", {})
    recipe = data.get("recipe") or next(
        (
            o.get("recipe")
            for o in data.get("options", [])
            if o["label"] == last.get("selected")
        ),
        None,
    )
    if not recipe:
        return None
    target = int(match[1])
    base = recipe.get("servings", servings(last["question"]))
    ratio = Fraction(target, base)
    items = recipe.get("ingredients")
    if not items:
        return harness.card(
            "chat",
            "이전 레시피에 계산 가능한 분량 정보가 없어요. 기준 인원과 재료별 양을 알려 주세요.",
        )
    scaled = harness.Recipe(
        title=recipe["title"],
        minutes=recipe["minutes"],
        available=[],
        extra=[
            harness.Ingredient(name=i["name"], amount=adjust(i["amount"], ratio))
            for i in items
        ],
        steps=[adjust(step, ratio) for step in recipe["steps"]],
    )
    stock = (await food.home(ctx))["stock"]
    scaled = recipe_stock.classify(scaled, recipe_stock.stock_names(stock))
    rendered = recipe_stock.for_client(scaled, stock)
    rendered["servings"] = target
    return harness.Card(
        type="recipe",
        message=f"{scaled.title} · {target}인분\n"
        + " · ".join(i.display() for i in scaled.available + scaled.extra)[:1300]
        + "\n"
        + rendered.get("stock_note", ""),
        data={"recipe": rendered},
    )
