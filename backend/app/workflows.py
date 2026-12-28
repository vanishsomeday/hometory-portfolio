"""Authenticated stock and ledger transactions."""

from datetime import date
from typing import Literal
from uuid import UUID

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
