from pathlib import Path
from typing import Literal

import httpx
from fastapi import Depends, FastAPI, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from . import (
    chat,
    food,
    ingredient_photos,
    photo_inspection,
    session,
    web_session,
    workflows,
)
from .bridge import bridge, lifespan
from .external import REGIONS, Price, Walk

app = FastAPI(title="AI Team5", version="0.1.0", lifespan=lifespan)
app.include_router(ingredient_photos.router)


WEB = Path(__file__).with_name("web")
app.mount("/static", StaticFiles(directory=WEB), name="static")


@app.get("/", include_in_schema=False)
async def index():
    return FileResponse(WEB / "index.html")


@app.get("/web/home")
async def dashboard(
    q: str | None = None, short: bool = False, ctx=Depends(session.current)
):
    home = await food.home(ctx)
    return food.Dashboard(home).view(q, short)


class Health(BaseModel):
    status: Literal["ok"] = "ok"
    version: Literal[1] = 1


@app.get("/health")
async def health(response: Response) -> Health:
    """Process liveness only. Never call the database or an AI provider."""
    response.headers["Cache-Control"] = "no-store"
    return Health()


app.include_router(session.router)
app.include_router(web_session.router)
app.include_router(chat.router)
app.include_router(food.router)
app.include_router(workflows.router)
app.include_router(photo_inspection.router)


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
        names = set()
        for item in home["stock"]:
            names.add(item["name"].replace(" ", ""))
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
    response.headers["Cache-Control"] = (
        "no-store, no-transform" if request.url.path == "/chat" else "no-store"
    )
    if request.url.path == "/" or request.url.path.startswith("/static/"):
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; img-src 'self' data: https://upload.wikimedia.org https://thumb.wikimedia.org https://tile.openstreetmap.org; object-src 'none'; frame-ancestors 'none'; "
            "base-uri 'none'; form-action 'self'"
        )
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
    return response


@app.exception_handler(RequestValidationError)
async def invalid(request, error):
    return JSONResponse({"detail": "invalid_request"}, status_code=422)


@app.exception_handler(httpx.HTTPError)
async def unavailable(request, error):
    return JSONResponse({"detail": "upstream_unavailable"}, status_code=503)
