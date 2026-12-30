"""Authenticated stock and ledger transactions."""

from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Literal
from uuid import UUID
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Depends, HTTPException
from pydantic import Field, model_validator

from . import food
from .session import current

router = APIRouter()


class Change(food.Contract):
    kind: Literal["add", "use"]
    name: str = Field(min_length=1, max_length=60)
    unit: str = Field(min_length=1, max_length=20)
    quantity: food.Qty = Field(multiple_of=0.001)
    location: str = Field(max_length=30)
    lot: UUID | None = None
    revision: UUID | None = None
    expected: food.Qty | None = None
    expiry_date: date | None = None
    estimated: bool = False

    @model_validator(mode="after")
    def check(self):
        if self.kind == "use" and (
            not self.lot
            or not self.revision
            or not self.expected
            or self.quantity > self.expected
        ):
            raise ValueError("invalid stock use")
        return self


class Batch(food.Contract):
    request_id: UUID
    items: list[Change] = Field(min_length=1, max_length=30)


@router.post("/food/batch")
async def batch(body: Batch, ctx=Depends(current)):
    return await food.rpc(
        ctx[1],
        "apply_stock_batch",
        {
            "k": str(body.request_id),
            "p": [x.model_dump(mode="json") for x in body.items],
        },
    )


class ExpenseLine(food.Contract):
    id: UUID
    name: str
    amount: food.Won
    food: bool


class Expense(food.Contract):
    id: UUID
    edit_id: UUID
    merchant: str = Field(min_length=1, max_length=60)
    day: date
    fixed: bool
    lines: list[ExpenseLine] = Field(min_length=1, max_length=30)


@router.post("/expenses/edit")
async def edit(body: Expense, ctx=Depends(current)):
    return await food.rpc(ctx[1], "edit_expense", {"p": body.model_dump(mode="json")})


@router.post("/expenses/revise")
async def revise(body: Expense, ctx=Depends(current)):
    if not body.lines or any(not x.name or len(x.name) > 80 for x in body.lines):
        raise HTTPException(422, "invalid_name")
    return await food.rpc(ctx[1], "revise_expense", {"p": body.model_dump(mode="json")})


class Period(food.Contract):
    first_day: date
    last_day: date


@router.post("/expenses/period")
async def expenses(body: Period, ctx=Depends(current)):
    if not 0 <= (body.last_day - body.first_day).days <= 366:
        raise HTTPException(422, "invalid_period")
    return await food.rpc(ctx[1], "expense_period", body.model_dump(mode="json"))


@router.post("/web/calendar/used")
async def calendar_used(body: Period, ctx=Depends(current)):
    if (
        not 0 <= (body.last_day - body.first_day).days <= 30
        or body.last_day == date.max
    ):
        raise HTTPException(422, "invalid_period")
    korea = ZoneInfo("Asia/Seoul")
    start = datetime.combine(body.first_day, datetime.min.time(), korea)
    end = datetime.combine(
        body.last_day + timedelta(days=1), datetime.min.time(), korea
    )
    # Filter candidate lots by use date, but compute the balance over their full history.
    params = {
        "select": "ingredient_name,used:inventory_movements!inner(),"
        "events:inventory_movements(kind,quantity_delta,created_at)",
        "used.kind": "eq.use",
        "used.created_at": f"gte.{start.isoformat()}",
        "used.and": f"(created_at.lt.{end.isoformat()})",
        "order": "id.asc",
        "limit": 500,
    }
    result = []
    while True:
        response = await ctx[1].get("/rest/v1/inventory_lots", params=params)
        response.raise_for_status()
        lots = response.json()
        for lot in lots:
            events = lot["events"]
            if not events or sum(Decimal(str(e["quantity_delta"])) for e in events):
                continue
            last = max(events, key=lambda e: datetime.fromisoformat(e["created_at"]))
            finished = datetime.fromisoformat(last["created_at"]).astimezone(korea)
            if last["kind"] == "use" and start <= finished < end:
                result.append(
                    {"day": finished.date().isoformat(), "name": lot["ingredient_name"]}
                )
        if len(lots) < params["limit"]:
            return result
        params["offset"] = params.get("offset", 0) + len(lots)
