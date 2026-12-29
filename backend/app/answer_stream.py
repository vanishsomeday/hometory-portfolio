"""Forward only the visible answer of an ordinary reply, never plan fields."""

import json
import re
from collections.abc import Callable
from contextvars import ContextVar

from pydantic_core import from_json

# Scoped to one chat task; tools, old jobs and offline decisions have no sink.
sink: ContextVar[Callable[[str], None] | None] = ContextVar("text_sink", default=None)


class IncompleteDecision(ValueError):
    """Provider stopped before a complete, validated decision was available."""


def visible_prefix(raw):
    try:
        obj = from_json(raw, allow_partial="trailing-strings")
    except ValueError:
        return ""
    if (
        not isinstance(obj, dict)
        or obj.get("tool") != "none"
        or obj.get("dish") is not None
    ):
        return ""
    answer = obj.get("answer")
    if not isinstance(answer, str) or len(answer) > 2000:
        return ""
    # Wait for the component before showing a possible numbered selection list.
    # A real set of instructions is still delivered intact in the final answer.
    return re.split(r"\n\s*1(?:[.)]|$)", answer, maxsplit=1)[0]


async def read_decision(response, schema, send):
    raw = ""
    sent = ""
    stopped = False
    usage = {}
    async for line in response.aiter_lines():
        if not line.startswith("data:"):
            continue
        chunk = line[5:].strip()
        if chunk == "[DONE]":
            if not stopped:
                break
            decision = schema.model_validate_json(raw)
            if sent and (
                decision.tool != "none" or not decision.answer.startswith(sent)
            ):
                raise ValueError("inconsistent answer")
            return decision, usage
        packet = json.loads(chunk)
        if packet.get("usage"):
            usage = packet["usage"]
        for choice in packet.get("choices", []):
            if choice.get("index", 0) != 0:
                continue
            if choice.get("finish_reason") == "length":
                raise IncompleteDecision("output_limit")
            if choice.get("finish_reason") == "stop":
                stopped = True
            delta = choice.get("delta") or {}
            if delta.get("refusal"):
                raise ValueError("refused")
            if not delta.get("content"):
                continue
            raw += delta["content"]
            if len(raw) > 32000:
                raise ValueError("oversized decision")
            answer = visible_prefix(raw)
            if answer.startswith(sent) and len(answer) > len(sent):
                send(answer[len(sent) :])
                sent = answer
    raise IncompleteDecision("incomplete")
