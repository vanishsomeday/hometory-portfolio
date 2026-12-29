"""Separate household reads from external providers on private stdio sessions."""

import asyncio
import logging
import os
import sys
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import HTTPException
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

from .external import KEYS
from .household import direct_read

log = logging.getLogger(__name__)

ALLOWED = frozenset(
    {
        "get_chat_profile",
        "get_restock",
        "get_inventory",
        "get_budget",
        "search_guides",
        "get_retail_prices",
        "get_monthly_foods",
        "find_recipes",
    }
)


HOUSEHOLD = frozenset(
    {"get_chat_profile", "get_restock", "get_inventory", "get_budget", "search_guides"}
)


class Bridge:
    def __init__(self, allowed=ALLOWED):
        self.allowed = allowed
        self.session = None
        self.ready = asyncio.Event()
        self.reset = asyncio.Event()
        self.stopping = False

    def stop(self):
        self.stopping = True
        self.reset.set()

    async def run(self):
        params = StdioServerParameters(
            command=sys.executable,
            cwd=str(Path(__file__).resolve().parents[1]),
            args=["-B", "-m", "app.tool_server"],
            env={
                k: os.environ[k]
                for k in (
                    ("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY")
                    if self.allowed == HOUSEHOLD
                    else KEYS
                    if self.allowed.isdisjoint(HOUSEHOLD)
                    else ("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", *KEYS)
                )
                if k in os.environ
            },
        )
        while not self.stopping:
            self.reset.clear()
            try:
                async with (
                    stdio_client(params) as streams,
                    ClientSession(*streams) as session,
                ):
                    async with asyncio.timeout(65):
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
            except Exception as exc:
                cause = exc
                while isinstance(cause, BaseExceptionGroup):
                    cause = cause.exceptions[0]
                log.warning("MCP session unavailable (%s)", type(cause).__name__)
            finally:
                self.ready.clear()
                self.session = None
            if not self.stopping:
                await asyncio.sleep(1)

    async def call(self, ctx, name, **args):
        if name not in self.allowed:
            raise HTTPException(403, "tool_not_allowed")
        meta = (
            {"session_token": ctx[1].headers["Authorization"].removeprefix("Bearer ")}
            if name in HOUSEHOLD
            else {}
        )
        session = None
        try:
            async with asyncio.timeout(65):
                await self.ready.wait()
            async with asyncio.timeout(20):
                session = self.session
                result = await session.call_tool(name, args, meta=meta)
        except Exception as exc:
            log.warning("MCP %s failed (%s)", name, type(exc).__name__)
            if (
                session is not None
                and self.session is session
                and isinstance(exc, (ConnectionError, EOFError, BrokenPipeError))
            ):
                self.reset.set()
            raise HTTPException(503, "tool_unavailable") from None
        if result.isError or not isinstance(result.structuredContent, dict):
            raise HTTPException(503, "tool_read_failed")
        return result.structuredContent


class ToolRouter:
    def __init__(self):
        self.household = Bridge(HOUSEHOLD)
        self.external = Bridge(ALLOWED - HOUSEHOLD)
        self.workers = {}

    def start(self, worker):
        if worker not in self.workers:
            worker.stopping = False
            self.workers[worker] = asyncio.create_task(worker.run())

    async def call(self, ctx, name, **args):
        if name not in ALLOWED:
            raise HTTPException(403, "tool_not_allowed")
        worker = self.household if name in HOUSEHOLD else self.external
        self.start(worker)
        # Never block household reads behind a cold stdio boot. The same
        # authenticated Supabase client, RLS and field projections apply.
        if worker is self.household and not worker.ready.is_set():
            return await direct_read(ctx[1], name, args)
        return await worker.call(ctx, name, **args)

    async def close(self):
        for worker in self.workers:
            worker.stop()
        await asyncio.gather(*self.workers.values())
        self.__init__()


bridge = ToolRouter()


@asynccontextmanager
async def lifespan(app):
    bridge.start(bridge.household)
    try:
        yield
    finally:
        await bridge.close()
