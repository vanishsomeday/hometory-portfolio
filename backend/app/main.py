from typing import Literal

import httpx
from fastapi import Depends, FastAPI, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from . import chat, food, session
from .bridge import bridge, lifespan
from .external import REGIONS, Price, Walk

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


@app.post("/external/price")
async def price(p: Price, ctx=Depends(session.current)):
    if p.region not in REGIONS:
        return {"status": "empty", "items": []}
    return await bridge.call(ctx, "get_retail_prices", params=p.model_dump(mode="json"))


@app.post("/external/walk")
async def walk(p: Walk, ctx=Depends(session.current)):
    if not p.origin.strip() and (p.lat is None or p.lon is None):
        return {"status": "empty", "items": []}
    return await bridge.call(
        ctx, "get_walk_routes", params=p.model_dump(exclude_none=True)
    )


@app.get("/external/month")
async def month(ctx=Depends(session.current)):
    result = await bridge.call(ctx, "get_monthly_foods", params={})
    if result["status"] in ("ok", "snapshot"):
        home = await bridge.call(ctx, "get_inventory")
        names = {x["name"].replace(" ", "") for x in home["stock"]}
        result["items"] = [
            x for x in result["items"] if x.replace(" ", "") not in names
        ]
        result["confirmed"] = [
            x for x in result.get("confirmed", []) if x in result["items"]
        ]
        if not result["items"]:
            result["status"] = "empty"
    return result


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
