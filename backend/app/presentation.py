"""Optional, single-process presentation access. Disabled without an in-memory seed."""

import asyncio
import math
import secrets
import time
from datetime import datetime
from pathlib import Path

from fastapi import HTTPException

END = datetime.fromisoformat("2026-12-31T18:00:00+09:00").timestamp()
SEED = Path("/dev/shm/hometory-presentation")
PREFIX = "presentation-"
ACCOUNT = "demo@team5.example.invalid"


class Presentation:
    def __init__(self):
        self.lock = asyncio.Lock()
        self.visitors: set[str] = set()
        self.refresh = None
        self.access = None
        self.renew_at = 0

    def close(self):
        self.visitors.clear()
        self.refresh = self.access = None
        self.renew_at = 0

    def remaining(self):
        seconds = math.ceil(END - time.time())
        if seconds <= 0:
            self.close()
            return 0
        return seconds

    async def token(self):
        from . import session

        async with self.lock:
            if not self.remaining():
                raise HTTPException(401, "presentation_ended")
            if self.access and time.time() < self.renew_at:
                return self.access
            if not self.refresh:
                self.refresh = SEED.read_text().strip()
                SEED.unlink()
                asyncio.get_running_loop().call_later(self.remaining(), self.close)
            renewed = await session.exchange(
                "refresh_token",
                {"refresh_token": self.refresh},
                required_email=ACCOUNT,
            )
            if not self.remaining():
                raise HTTPException(401, "presentation_ended")
            self.refresh = renewed.refresh_token
            self.access = renewed.access_token
            self.renew_at = time.time() + max(1, renewed.expires_in - 90)
            return self.access

    async def start(self):
        if not self.remaining() or not (self.refresh or SEED.is_file()):
            return None
        await self.token()
        if len(self.visitors) >= 4096:
            raise HTTPException(429, "presentation_busy")
        handle = PREFIX + secrets.token_urlsafe(32)
        self.visitors.add(handle)
        return {
            "access_token": handle,
            "expires_in": self.remaining(),
            "presentation": True,
        }

    async def resolve(self, handle):
        if not self.remaining() or handle not in self.visitors:
            raise HTTPException(401, "presentation_ended")
        return await self.token()


demo = Presentation()
