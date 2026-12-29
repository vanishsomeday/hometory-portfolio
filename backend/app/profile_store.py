"""Bridge the existing meal_v1 RPC and the independent chat_v1 profile."""

import asyncio

import httpx

from . import memory

FIELD = "_chat_v1"
WALLET = "_wallet_v1"
SHOPPING = "_shopping_v1"
# One Uvicorn process on the existing service. Keep related preference and
# chat writes in one critical section until the DB can do its own CAS.
_locks = [asyncio.Lock() for _ in range(64)]


def lock(uid):
    return _locks[hash(uid) % len(_locks)]


def missing(response):
    return response.status_code == 404 and "PGRST202" in response.text


def public_preferences(data):
    return {k: v for k, v in data.items() if k not in (FIELD, WALLET, SHOPPING)}


async def existing(client):
    r = await client.post("/rest/v1/rpc/food_home", json={})
    r.raise_for_status()
    return r.json()["preferences"]


async def read(client, *, preferences=None):
    r = await client.post("/rest/v1/rpc/chat_profile", json={})
    if missing(r):
        if preferences is None:
            preferences = await existing(client)
        return memory.project(preferences.get(FIELD, {}))
    r.raise_for_status()
    return memory.project(r.json())


async def replace(ctx, previous, replacement, rpc):
    uid, client = ctx
    async with lock(uid):
        try:
            return await rpc(
                client,
                "replace_chat_profile",
                {
                    "previous": previous,
                    "replacement": replacement,
                },
            )
        except httpx.HTTPStatusError as exc:
            if not missing(exc.response):
                raise
        prefs = await existing(client)
        if prefs.get(FIELD, {}) != previous:
            return False
        if replacement:
            prefs[FIELD] = memory.project(replacement)
        else:
            prefs.pop(FIELD, None)
        await rpc(client, "meal_memory", {"p": prefs})
        return (await existing(client)).get(FIELD, {}) == replacement


async def save_preferences(ctx, preferences, rpc):
    uid, client = ctx
    async with lock(uid):
        old = await existing(client)
        for key in (FIELD, WALLET, SHOPPING):
            if key in old:
                preferences[key] = old[key]
        await rpc(client, "meal_memory", {"p": preferences})


async def save_wallet(ctx, budgets, rpc):
    uid, client = ctx
    async with lock(uid):
        prefs = await existing(client)
        if budgets:
            prefs[WALLET] = budgets
        else:
            prefs.pop(WALLET, None)
        await rpc(client, "meal_memory", {"p": prefs})
