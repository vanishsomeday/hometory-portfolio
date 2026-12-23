"""Shared allowlisted projections for stdio and authenticated startup reads."""


def snapshot(data, inventory):
    return {
        "stock": [
            {k: s[k] for k in ("name", "quantity", "unit")} for s in data["stock"]
        ]
        if inventory
        else [],
        "preferences": data["preferences"],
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
    if name == "search_guides":
        r = await client.post("/rest/v1/rpc/search_guides", json=search_params(**args))
        r.raise_for_status()
        return r.json()
    if name not in ("get_budget", "get_inventory"):
        raise ValueError("not a household read")
    r = await client.post("/rest/v1/rpc/food_home", json={})
    r.raise_for_status()
    return snapshot(r.json(), name == "get_inventory")
