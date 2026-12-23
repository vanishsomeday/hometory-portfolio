import json
import os
from typing import Literal
from uuid import UUID

import httpx
from pydantic import BaseModel, ConfigDict, Field, model_validator

ActionID = Literal["cook", "delivery"]
Kind = Literal[
    "chat",
    "meal_selection",
    "recipe",
    "delivery",
    "inventory",
    "budget",
    "guide",
    "checklist",
    "receipt",
    "confirmation",
    "comparison",
    "walk",
    "error",
]


class Input(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    request_id: UUID
    message: str | None = Field(default=None, min_length=1, max_length=400)
    action: ActionID | None = None

    @model_validator(mode="after")
    def one_input(self):
        if (self.message is None) == (self.action is None):
            raise ValueError("one input required")
        return self


class Action(BaseModel):
    id: ActionID
    label: str


class Card(BaseModel):
    version: Literal[1] = 1
    type: Kind
    state: Literal["ready", "needs_input", "pending", "saved", "error"] = "ready"
    message: str = Field(min_length=1, max_length=2000)
    actions: list[Action] = []
    data: dict = {}
    sources: list[dict] = []


def card(kind: Kind, text: str):
    actions = (
        [
            Action(id="cook", label="집에서 요리"),
            Action(id="delivery", label="배달로 먹기"),
        ]
        if kind == "meal_selection"
        else []
    )
    return Card(type=kind, message=text, actions=actions)


def local(body: Input):
    if body.action == "cook":
        return Card(
            type="recipe",
            state="needs_input",
            message="어떤 재료로 요리할까요? 가진 재료와 조리 시간을 알려 주세요.",
        )
    if body.action == "delivery":
        return Card(
            type="delivery",
            state="needs_input",
            message="배달비를 포함해 얼마까지 쓸 수 있나요? 먹고 싶은 메뉴도 알려 주세요.",
        )
    if (body.message or "").rstrip(" .!?") in (
        "배고파",
        "밥 뭐 먹지",
        "뭐 먹지",
        "오늘 뭐 먹지",
    ):
        return card("meal_selection", "오늘은 어떻게 먹을까요?")
    return None


SYSTEM = """한국어 1인 가구 생활 도우미. 질문에 짧고 구체적으로 답한다. 첫 줄에는 식사 방법 선택이 필요한 경우에만 MEAL, 그 외 CHAT을 쓰고 다음 줄부터 답한다. 부정 표현을 구분한다. 재고, 거래, 개인 기억, 시세, 외부 조회와 저장은 아직 연결되지 않았다. 지출이나 재고를 변경했다고 말하거나 임의의 개인정보, 수치, 출처를 만들지 마라. 정보가 부족하면 확인 질문 하나를 한다."""


class ProviderError(Exception):
    pass


async def generate(message: str):
    key = os.environ.get("OPENAI_API_KEY")
    if not key:
        raise ProviderError("model_unconfigured")
    params = {
        "model": os.getenv("OPENAI_MODEL", "gpt-4.1-mini"),
        "store": False,
        "messages": [
            {"role": "system", "content": SYSTEM},
            {"role": "user", "content": message},
        ],
        "max_completion_tokens": 300,
        "stream": True,
        "stream_options": {"include_usage": True},
    }
    async with httpx.AsyncClient(timeout=35) as client:
        async with client.stream(
            "POST",
            "https://api.openai.com/v1/chat/completions",
            headers={"Authorization": "Bearer " + key},
            json=params,
        ) as response:
            if response.status_code != 200:
                raise ProviderError(
                    "model_limit"
                    if response.status_code == 429
                    else "model_unavailable"
                )
            header = ""
            started = False
            finished = False
            async for line in response.aiter_lines():
                if not line.startswith("data:"):
                    continue
                data = line[5:].strip()
                if data == "[DONE]":
                    if not finished:
                        raise ProviderError("incomplete")
                    return
                obj = json.loads(data)
                if obj.get("usage"):
                    yield "usage", obj["usage"]
                for choice in obj.get("choices", []):
                    if choice.get("finish_reason") == "stop":
                        finished = True
                    delta = choice["delta"].get("content") or ""
                    if not started:
                        header += delta
                        if "\n" not in header and len(header) < 16:
                            continue
                        mode, _, rest = header.partition("\n")
                        started = True
                        yield (
                            "kind",
                            "meal_selection" if mode.strip() == "MEAL" else "chat",
                        )
                        delta = rest if mode.strip() in ("CHAT", "MEAL") else header
                    if delta:
                        yield "text_delta", delta
            raise ProviderError("incomplete")
