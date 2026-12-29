"""Shared allowlisted projections for stdio and authenticated startup reads."""

from . import food_units, profile_store, restock, rotation


def snapshot(data, inventory):
    day = rotation.today()

    def projected(row):
        item = food_units.annotate(rotation.dated(row, day))
        if "unit_hint" in item:
            item["unit"] = (
                (item["unit_hint"] + "(추정)") if item["unit_hint"] else "(단위 미확인)"
            )
        return item

    return {
        "stock": [
            {
                k: s[k]
                for k in (
                    "name",
                    "quantity",
                    "unit",
                    "days_left",
                    "check_date",
                    "estimated",
                    "expiry_type",
                )
                if k in s
            }
            for s in (projected(row) for row in data["stock"])
        ]
        if inventory
        else [],
        "preferences": profile_store.public_preferences(data["preferences"]),
        "spent": data["spent"],
    }


def search_params(terms, features):
    if (
        len(terms) > 16
        or any(len(term) > 20 for term in terms)
        or len(features) != 8
        or not all(0 <= f <= 1 for f in features)
    ):
        raise ValueError("bad search")
    return {"terms": terms, "features": features}


async def direct_read(client, name, args):
    if name == "get_restock":
        return await restock.read(client)
    if name == "get_chat_profile":
        return await profile_store.read(client)
    if name == "search_guides":
        r = await client.post("/rest/v1/rpc/search_guides", json=search_params(**args))
        r.raise_for_status()
        return r.json()
    if name not in ("get_budget", "get_inventory"):
        raise ValueError("not a household read")
    r = await client.post("/rest/v1/rpc/food_home", json={})
    r.raise_for_status()
    return snapshot(r.json(), name == "get_inventory")
