from typing import Literal

import httpx
from fastapi import FastAPI, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from . import chat, food, session
from .bridge import lifespan

app = FastAPI(title="AI Team5", version="0.1.0", lifespan=lifespan)


class Health(BaseModel):
    status: Literal["ok"] = "ok"
    version: Literal[1] = 1


@app.get("/health")
async def health(response: Response) -> Health:
    """Process liveness only. Never call the database or an AI provider."""
    response.headers["Cache-Control"] = "no-store"
    return Health()


app.include_router(session.router)
app.include_router(chat.router)
app.include_router(food.router)


@app.middleware("http")
async def no_cache(request: Request, call_next):
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    return response


@app.exception_handler(RequestValidationError)
async def invalid(request, error):
    return JSONResponse({"detail": "invalid_request"}, status_code=422)


@app.exception_handler(httpx.HTTPError)
async def unavailable(request, error):
    return JSONResponse({"detail": "upstream_unavailable"}, status_code=503)
