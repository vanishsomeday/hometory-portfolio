"""Account-scoped web conversation archive, separate from model memory and jobs."""

from uuid import UUID

import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import Field, ValidationError

from . import food, harness, session

router = APIRouter(prefix="/web/history")


class RemoveThread(food.Contract):
    thread: UUID


@router.post("/remove")
async def remove(body: RemoveThread, ctx=Depends(session.current)):
    removed = await food.rpc(
        ctx[1], "remove_web_thread", {"p_thread": str(body.thread)}
    )
    if removed is not True:
        raise HTTPException(409, "history_not_removed")
    return True


class Choice(food.Contract):
    thread: UUID
    request_id: UUID
    selected: str = Field(min_length=1, max_length=60)


class Turn(food.Contract):
    thread: UUID
    request_id: UUID
    title: str
    question: str
    card: harness.Card
    selected: str | None


class Thread(food.Contract):
    thread: UUID
    title: str


@router.get("/threads")
async def threads(ctx=Depends(session.current)) -> list[Thread]:
    return await food.rpc(ctx[1], "web_threads")


@router.get("")
async def recent(
    thread: UUID | None = None, before: UUID | None = None, ctx=Depends(session.current)
):
    params = {}
    if thread:
        params["p_thread"] = str(thread)
    if before:
        params["p_before"] = str(before)
    rows = await food.rpc(ctx[1], "web_turns", params)
    turns = []
    for row in reversed(rows):
        try:
            turn = Turn.model_validate(row)
            turn.card = harness.numbered_prompt(turn.card)
            turns.append(turn)
        except ValidationError:
            # One obsolete card must not hide other conversations.
            continue
    return {
        "turns": turns,
        "before": rows[-1]["request_id"] if len(rows) == 100 else None,
    }


@router.post("/choice")
async def select(choice: Choice, ctx=Depends(session.current)):
    saved = await food.rpc(
        ctx[1],
        "save_web_turn",
        {
            "p_thread": str(choice.thread),
            "p_request": str(choice.request_id),
            "p_question": None,
            "p_card": None,
            "p_selected": choice.selected,
        },
    )
    if saved is not True:
        raise HTTPException(409, "invalid_selection")
    return True


async def archive(client, thread, body, result):
    if not thread:
        return result
    question = (
        body.message
        or body.seasonal_ingredient
        or next(
            a.label
            for a in harness.card("meal_selection", "선택").actions
            if a.id == body.action
        )
    )
    try:
        saved = await food.rpc(
            client,
            "save_web_turn",
            {
                "p_thread": str(thread),
                "p_request": str(body.request_id),
                "p_question": question,
                "p_card": result,
                "p_selected": None,
            },
        )
        if saved is True:
            return result
    except (HTTPException, httpx.HTTPError, ValueError):
        pass
    # A failed archive must not prompt a second paid chat request.
    return result | {"history_saved": False}
