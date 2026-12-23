"""Build one request plan. Only the chosen tool may contribute private data."""

import json
import re
from dataclasses import dataclass

from . import food, guides, options


@dataclass(frozen=True)
class Plan:
    mode: str | None
    history: tuple
    tool: str | None = None
    read: str | None = None
    walk: dict | None = None
    query: tuple | None = None
    slots: tuple = ()
    constraints: tuple = ()
    exclude: tuple = ()


def plan(body):
    text = options.compact(body.message)
    history = tuple(options.active_history(body))
    previous = history[-1].kind if history else None
    if not body.action:
        read = food.read_intent(text, previous)
        if read:
            return Plan(
                read,
                history,
                "get_budget" if read == "budget" else "get_inventory",
                read,
            )
        walk = options.walk_request(body)
        if walk:
            return Plan("walk", history, walk=walk)
        query = guides.plan(text)
        if query is None and options.guide_followup(text):
            for turn in reversed(history):
                if turn.kind != "guide":
                    break
                query = guides.plan(turn.question + " " + text)
                if query:
                    break
        if query is not None:
            return Plan("guide", history, query=query)
    mode = body.action or options.decide(text, history)
    if mode not in ("cook", "delivery"):
        return Plan(mode, history, slots=tuple(options.time_slots(body, history)))
    # Keep refinements across short follow-ups, but never resurrect a cancelled method.
    kind = "recipe" if mode == "cook" else "delivery"
    chain = []
    for turn in reversed(history):
        if (
            turn.kind == "chat"
            and options.meal_method(options.compact(turn.question)) != "cancel"
        ):
            continue
        if turn.kind != kind:
            break
        chain.append(turn)
    excluded = (
        tuple(dict.fromkeys(label for turn in chain for label in turn.choices))
        if re.search("다른|새로|말고|또추천", text)
        else ()
    )
    conditions = tuple(t.question for t in reversed(chain) if t.question)
    return Plan(
        mode,
        history,
        "get_inventory" if mode == "cook" else "get_budget",
        constraints=conditions,
        exclude=excluded,
    )


def contextual(body, message, decision=None):
    decision = decision or plan(body)
    turns = decision.history
    if not turns:
        return message
    meal = decision.mode in ("delivery", "cook")
    reference = options.related(body.message or "") or any(
        label in (body.message or "") for t in turns for label in t.choices
    )
    history = []
    for turn in turns:
        if decision.mode == "delivery" and turn.kind in ("inventory", "recipe"):
            continue
        if not meal and not reference and turn.kind in ("inventory", "budget"):
            continue
        if turn.kind == "walk":
            history.append(
                {"topic": "산책", "minutes": turn.minutes, "selected": turn.selected}
            )
        elif (
            meal
            and turn.kind in ("delivery", "recipe")
            and not turn.selected
            and not reference
        ):
            continue
        else:
            history.append(turn.model_dump(exclude_none=True))
    state = {"history": history}
    if meal:
        state.update(
            method=decision.mode,
            requests=decision.constraints,
            constraints=next(
                (
                    t.constraints
                    for t in reversed(turns)
                    if t.kind == "delivery" and t.constraints
                ),
                [],
            )
            if decision.mode == "delivery" and decision.constraints
            else [],
            excluded=decision.exclude,
        )
    return (
        "참고용 대화 상태 JSON: "
        + json.dumps(state, ensure_ascii=False)
        + "\n현재 요청: "
        + message
    )
