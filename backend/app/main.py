from typing import Literal

from fastapi import FastAPI, Response
from pydantic import BaseModel

app = FastAPI(title="AI Team5", version="0.1.0")


class Health(BaseModel):
    status: Literal["ok"] = "ok"
    version: Literal[1] = 1


@app.get("/health")
async def health(response: Response) -> Health:
    """Process liveness only. Never call the database or an AI provider."""
    response.headers["Cache-Control"] = "no-store"
    return Health()
