"""One supervised stdio session per FastAPI process, never a public MCP port."""

import asyncio
import os
import sys
from contextlib import asynccontextmanager, suppress
from pathlib import Path

from fastapi import HTTPException
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

from .external import KEYS

ALLOWED = frozenset(
    {
        "get_inventory",
        "get_budget",
        "search_guides",
        "get_retail_prices",
        "get_monthly_foods",
        "find_recipes",
        "get_walk_routes",
    }
)


class Bridge:
    def __init__(self):
        self.session = None
        self.ready = asyncio.Event()
        self.reset = asyncio.Event()

    async def run(self):
        params = StdioServerParameters(
            command=sys.executable,
            cwd=str(Path(__file__).resolve().parents[1]),
            args=["-B", "-m", "app.tool_server"],
            env={
                k: os.environ[k]
                for k in ("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", *KEYS)
                if k in os.environ
            },
        )
        while True:
            self.reset.clear()
            try:
                async with (
                    stdio_client(params) as streams,
                    ClientSession(*streams) as session,
                ):
                    async with asyncio.timeout(15):
                        await session.initialize()
                        available = (await session.list_tools()).tools
                        if {t.name for t in available} != ALLOWED or not all(
                            t.annotations and t.annotations.readOnlyHint
                            for t in available
                        ):
                            raise ValueError("invalid tool registry")
                    self.session = session
                    self.ready.set()
                    await self.reset.wait()
            except Exception:
                # Never log stdio frames, which carry request metadata.
                pass
            finally:
                self.ready.clear()
                self.session = None
            await asyncio.sleep(1)

    async def call(self, ctx, name, **args):
        if name not in ALLOWED:
            raise HTTPException(403, "tool_not_allowed")
        token = ctx[1].headers["Authorization"].removeprefix("Bearer ")
        try:
            async with asyncio.timeout(20):
                await self.ready.wait()
                session = self.session
                result = await session.call_tool(
                    name, args, meta={"session_token": token}
                )
        except Exception:
            self.reset.set()
            raise HTTPException(503, "tool_unavailable") from None
        if result.isError or not isinstance(result.structuredContent, dict):
            raise HTTPException(503, "tool_read_failed")
        return result.structuredContent


bridge = Bridge()


@asynccontextmanager
async def lifespan(app):
    worker = asyncio.create_task(bridge.run())
    try:
        yield
    finally:
        worker.cancel()
        with suppress(asyncio.CancelledError):
            await worker
