"""Private read-only MCP server. The authenticated host supplies identity in request metadata."""

from typing import Any

from mcp.server.fastmcp import Context, FastMCP
from mcp.types import ToolAnnotations

from .external import lookup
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
        response = await client.post("/rest/v1/rpc/" + function, json=params)
        if not response.is_success:
            raise ValueError("read failed")
        return response.json()


@server.tool(annotations=READ_ONLY)
async def get_inventory(ctx: Context) -> dict[str, Any]:
    """Read the signed-in household's current stock, cooking preferences and weekly spend."""
    data = await read(ctx, "food_home", {})
    return {
        "stock": [
            {k: s[k] for k in ("name", "quantity", "unit")} for s in data["stock"]
        ],
        "preferences": data["preferences"],
        "spent": data["spent"],
    }


@server.tool(annotations=READ_ONLY)
async def get_budget(ctx: Context) -> dict[str, Any]:
    """Read weekly food spending and delivery preferences without purchase details."""
    data = await read(ctx, "food_home", {})
    return {"stock": [], "preferences": data["preferences"], "spent": data["spent"]}


@server.tool(annotations=READ_ONLY)
async def search_guides(
    terms: list[str], features: list[float], ctx: Context
) -> dict[str, Any]:
    """Search reviewed household guidance using approved keywords and concept weights."""
    if (
        len(terms) > 16
        or any(len(term) > 20 for term in terms)
        or len(features) != 8
        or not all(0 <= f <= 1 for f in features)
    ):
        raise ValueError("bad search")
    return await read(ctx, "search_guides", {"terms": terms, "features": features})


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


@server.tool(
    annotations=ToolAnnotations(
        readOnlyHint=True, destructiveHint=False, openWorldHint=True
    )
)
async def get_walk_routes(params: dict) -> dict[str, Any]:
    return await lookup("TMAP", params)


if __name__ == "__main__":
    server.run(transport="stdio")
