"""Rank repeat purchases from confirmed lots. Never write inventory or expenses."""

import asyncio
import json
import re
from collections import defaultdict
from datetime import date, timedelta
from itertools import pairwise
from statistics import median
from typing import Literal

from fastapi import HTTPException

from . import food, profile_store, rotation


def canonical(name):
    name = " ".join(name.split())
    return "계란" if name == "달걀" else name


def choices(preferences, today):
    state = preferences.get(profile_store.SHOPPING, {})
    return {
        name: value
        for name, value in state.items()
        if value in ("list", "mute") or value >= today.isoformat()
    }


def rank(home, history, today, profile=None):
    prefs = home["preferences"]
    saved = choices(prefs, today)
    result = {
        "shopping": [k for k, v in saved.items() if v == "list"],
        "hidden": [k for k, v in saved.items() if v != "list"],
        "suggestions": [],
    }
    # food_home caps the stock projection at 300. Don't infer absence from a partial list.
    if len(home["stock"]) >= 300:
        return result
    stock = defaultdict(lambda: defaultdict(float))
    for item in home["stock"]:
        if item["quantity"] > 0:
            stock[canonical(item["name"])][item["unit"]] += item["quantity"]
    purchases = defaultdict(lambda: defaultdict(lambda: defaultdict(float)))
    for row in history:
        try:
            day = date.fromisoformat(row["purchased_at"])
        except (TypeError, ValueError):
            continue
        entry = row["transaction_items"]
        name = canonical(row["ingredient_name"])
        if (
            name
            and 0 <= (today - day).days < 180
            and entry.get("quantity")
            and entry.get("unit")
        ):
            purchases[name][day][entry["unit"]] += entry["quantity"]
    avoid = {
        canonical(n) for n in re.split("[,，/·\\s]+", prefs.get("avoid") or "") if n
    }
    likes = {
        canonical(n) for n in re.split("[,，/·\\s]+", prefs.get("likes") or "") if n
    }
    for ingredient, preference in (profile or {}).items():
        if preference == "기피":
            avoid.add(canonical(ingredient))
        elif preference == "선호":
            likes.add(canonical(ingredient))
    ranked = []
    for name, batches in purchases.items():
        if len(batches) < 3 or name in saved or name in avoid:
            continue
        days = sorted(batches)
        gaps = [(b - a).days for a, b in pairwise(days)]
        cycle = median(gaps[-6:])
        age = (today - days[-1]).days
        # Stop prompting for abandoned habits and recently bought items.
        if not 0.7 * cycle <= age <= min(90, 3 * cycle):
            continue
        current = stock[name]
        ratio = 0
        label = "냉장노트에 없어요"
        if current:
            units = {unit for batch in batches.values() for unit in batch}
            if len(units) != 1 or units != set(current) or "보유분" in units:
                continue
            unit, left = next(iter(current.items()))
            ratio = left / median([batch[unit] for batch in batches.values()])
            if ratio > 0.3:
                continue
            label = f"{left:,.3f}".rstrip("0").rstrip(".") + unit + " 남았어요"
        regularity = sum(0.5 * cycle <= g <= 1.5 * cycle for g in gaps) / len(gaps)
        score = (
            25 * min(1, len(days) / 8)
            + 25 * min(1, age / cycle)
            + 30 * (1 - ratio)
            + 15 * regularity
            + 5 * (name in likes)
        )
        reason = f"{label} · 보통 {cycle:g}일마다 구매 · 마지막 구매 {age}일 전"
        ranked.append((-score, name, reason))
    result["suggestions"] = [
        {"name": name, "reason": reason} for _, name, reason in sorted(ranked)[:3]
    ]
    return result


async def read(client):
    today = rotation.today()
    # The authenticated client's RLS also applies to the embedded line item.
    # Keep sold-out lots, exclude stock checks and expenses without inventory.
    home, history = await asyncio.gather(
        food.rpc(client, "food_home"),
        client.get(
            "/rest/v1/inventory_lots",
            params={
                "select": "ingredient_name,purchased_at,transaction_items!inner(quantity,unit)",
                "purchased_at": "gte." + (today - timedelta(days=179)).isoformat(),
                "and": f"(purchased_at.lte.{today.isoformat()})",
                "order": "purchased_at.desc,id.desc",
                "limit": 1000,
            },
        ),
    )
    history.raise_for_status()
    profile = await profile_store.read(client, preferences=home["preferences"])
    return rank(home, history.json(), today, profile)


class Feedback(food.Contract):
    name: food.Name
    action: Literal["list", "later", "mute", "remove"]


async def update(ctx, event):
    uid, client = ctx
    async with profile_store.lock(uid):
        prefs = await profile_store.existing(client)
        today = rotation.today()
        state = choices(prefs, today)
        name = canonical(event.name)
        if event.action == "remove":
            state.pop(name, None)
        else:
            state[name] = (
                (today + timedelta(days=6)).isoformat()
                if event.action == "later"
                else event.action
            )
        if state:
            prefs[profile_store.SHOPPING] = state
        else:
            prefs.pop(profile_store.SHOPPING, None)
        # Reserve room for the independent chat, wallet and taste fields in meal_v1.
        if (
            len(json.dumps(state, ensure_ascii=False)) > 500
            or len(json.dumps(prefs, ensure_ascii=False)) > 2000
        ):
            raise HTTPException(409, "shopping_full")
        await food.rpc(client, "meal_memory", {"p": prefs})
    return True


def answer(data):
    lines = []
    if data["shopping"]:
        lines.append("장보기 목록 · " + ", ".join(data["shopping"]))
    if data["suggestions"]:
        lines.append("슬슬 살 때예요")
        lines.extend(f"• {x['name']} · {x['reason']}" for x in data["suggestions"])
    return (
        "\n".join(lines)
        or "지금은 다시 살 만한 재료가 보이지 않아요. 같은 재료를 서로 다른 날에 세 번 이상 구매하면 재고와 구매 주기를 함께 살펴봐요."
    )
