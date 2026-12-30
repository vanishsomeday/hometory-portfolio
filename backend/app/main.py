from pathlib import Path
from typing import Literal

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from . import (
    chat,
    food,
    ingredient_photos,
    memory,
    photo_inspection,
    profile_store,
    restock,
    session,
    spending,
    web_history,
    web_session,
    workflows,
)
from .bridge import bridge, lifespan
from .external import REGIONS, Price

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


@app.get("/web/memory")
async def remembered(ctx=Depends(session.current)):
    return await bridge.call(ctx, "get_chat_profile")


def equipment_settings(profile):
    return {
        "facts": profile,
        "groups": {
            "생활 가전·설비": sorted(memory.HOME),
            "주방 가전·조리도구": sorted(memory.TOOLS),
        },
        "limit": memory.LIMIT,
    }


@app.get("/web/equipment")
async def equipment(ctx=Depends(session.current)):
    return equipment_settings(await profile_store.read(ctx[1]))


class EquipmentChange(BaseModel, extra="forbid"):
    name: str
    previous: Literal["있음", "없음"] | None
    state: Literal["있음", "없음"] | None


@app.post("/web/equipment")
async def edit_equipment(change: EquipmentChange, ctx=Depends(session.current)):
    return await save_equipment([change], ctx)


class EquipmentBatch(BaseModel, extra="forbid"):
    changes: list[EquipmentChange] = Field(min_length=1, max_length=64)


@app.post("/web/equipment/batch")
async def edit_equipment_batch(batch: EquipmentBatch, ctx=Depends(session.current)):
    return await save_equipment(batch.changes, ctx)


async def save_equipment(changes, ctx):
    names = {change.name for change in changes}
    if len(names) != len(changes) or not names <= memory.HOME | memory.TOOLS:
        raise HTTPException(422)
    profile = await profile_store.read(ctx[1])
    updated = profile.copy()
    for change in changes:
        if profile.get(change.name) != change.previous:
            raise HTTPException(409)
        if change.state is None:
            updated.pop(change.name, None)
        else:
            updated[change.name] = change.state
    if len(updated) > memory.LIMIT:
        raise HTTPException(422)
    if updated != profile and not await profile_store.replace(
        ctx, profile, updated, food.rpc
    ):
        raise HTTPException(409)
    return equipment_settings(updated)


@app.get("/food/restock")
async def shopping(ctx=Depends(session.current)):
    return await bridge.call(ctx, "get_restock")


@app.post("/food/restock")
async def shopping_feedback(body: restock.Feedback, ctx=Depends(session.current)):
    return await restock.update(ctx, body)


@app.get("/web/expenses/month")
async def monthly_expenses(ctx=Depends(session.current)):
    return await spending.current_month(ctx)


@app.post("/web/budgets")
async def update_budgets(body: spending.WalletBudget, ctx=Depends(session.current)):
    return await spending.save_budget(ctx, body)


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
app.include_router(web_history.router)
app.include_router(chat.router)
app.include_router(food.router)
app.include_router(workflows.router)
app.include_router(photo_inspection.router)


@app.post("/external/price")
async def price(p: Price, ctx=Depends(session.current)):
    if p.region not in REGIONS:
        return {"status": "empty", "items": []}
    return await bridge.call(ctx, "get_retail_prices", params=p.model_dump(mode="json"))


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
            "default-src 'self'; img-src 'self' data: https://upload.wikimedia.org https://thumb.wikimedia.org; object-src 'none'; frame-ancestors 'none'; "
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
