"""Private read-only MCP server. The authenticated host supplies identity in request metadata."""

from typing import Any

from mcp.server.fastmcp import Context, FastMCP
from mcp.types import ToolAnnotations

from . import profile_store, restock
from .external import lookup
from .household import search_params, snapshot
from .session import database

server = FastMCP("household", log_level="ERROR")
READ_ONLY = ToolAnnotations(
    readOnlyHint=True, destructiveHint=False, openWorldHint=False
)


async def read(ctx: Context, function: str, params: dict):
    meta = ctx.request_context.meta
    token = getattr(meta, "session_token", None)
    if not isinstance(token, str) or not token or len(token) > 8192:
        raise ValueError("authentication required")
    # Each call is bound to its own JWT. Both RPCs verify auth.uid and team membership.
    async with database(token) as client:
        if function == "restock":
            return await restock.read(client)
        if function == "chat_profile":
            return await profile_store.read(client)
        response = await client.post("/rest/v1/rpc/" + function, json=params)
        if not response.is_success:
            raise ValueError("read failed")
        return response.json()


@server.tool(annotations=READ_ONLY)
async def get_chat_profile(ctx: Context) -> dict[str, Any]:
    """Read bounded household facts for this authenticated account only."""
    return await read(ctx, "chat_profile", {})


@server.tool(annotations=READ_ONLY)
async def get_inventory(ctx: Context) -> dict[str, Any]:
    """Read the signed-in household's current stock, cooking preferences and weekly spend."""
    data = await read(ctx, "food_home", {})
    return snapshot(data, True)


@server.tool(annotations=READ_ONLY)
async def get_restock(ctx: Context) -> dict[str, Any]:
    """Return only the user's shopping list, feedback and repeat purchase suggestions."""
    return await read(ctx, "restock", {})


@server.tool(annotations=READ_ONLY)
async def get_budget(ctx: Context) -> dict[str, Any]:
    """Read weekly food spending without purchase details."""
    data = await read(ctx, "food_home", {})
    return snapshot(data, False)


@server.tool(annotations=READ_ONLY)
async def search_guides(
    terms: list[str], features: list[float], ctx: Context
) -> dict[str, Any]:
    """Search reviewed household guidance using approved keywords and concept weights."""
    return await read(ctx, "search_guides", search_params(terms, features))


@server.tool(
    annotations=ToolAnnotations(
        readOnlyHint=True, destructiveHint=False, openWorldHint=True
    )
)
async def get_retail_prices(params: dict) -> dict[str, Any]:
    return await lookup("KAMIS", params)


@server.tool(
    annotations=ToolAnnotations(
        readOnlyHint=True, destructiveHint=False, openWorldHint=True
    )
)
async def get_monthly_foods(params: dict) -> dict[str, Any]:
    return await lookup("NONGSARO", params)


@server.tool(
    annotations=ToolAnnotations(
        readOnlyHint=True, destructiveHint=False, openWorldHint=True
    )
)
async def find_recipes(params: dict) -> dict[str, Any]:
    return await lookup("FOODSAFETY", params)


if __name__ == "__main__":
    server.run(transport="stdio")
