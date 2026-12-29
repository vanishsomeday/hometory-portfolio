"""Short-lived deployment check. No user data or public endpoint."""

import json
import os
import re
import time

import httpx

CANDIDATES = (
    "gpt-5.4-mini",
    "gpt-5.4",
    "gpt-5.2",
    "gpt-5.1",
    "gpt-4.1-mini",
    "gpt-4.1",
    "gpt-4o-mini",
    "gpt-4o",
    "gpt-5.4-nano",
)
SCHEMA = {
    "type": "object",
    "properties": {"days": {"type": "integer"}},
    "required": ["days"],
    "additionalProperties": False,
}


def report(*fields):
    print("model_check_v1", *fields, flush=True)


def probe(client):
    reply = client.get("/models")
    if reply.status_code != 200:
        report("list_failed", reply.status_code)
        return
    names = sorted(
        {
            m["id"]
            for m in reply.json()["data"]
            if re.fullmatch(r"gpt-[1-5](?:[.][0-9]+|o)?(?:-[a-z0-9.]+)*", m["id"])
        }
    )
    for start in range(0, len(names), 12):
        report("listed", *names[start : start + 12])
    selected = [m for m in CANDIDATES if m in names][:5]
    for name in selected:
        try:
            r = client.post(
                "/chat/completions",
                json={
                    "model": name,
                    "store": False,
                    "max_completion_tokens": 128,
                    "messages": [{"role": "user", "content": "일주일은 며칠인가요?"}],
                    "response_format": {
                        "type": "json_schema",
                        "json_schema": {
                            "name": "period",
                            "strict": True,
                            "schema": SCHEMA,
                        },
                    },
                },
            )
            if r.status_code != 200:
                report("http", name, r.status_code)
                if r.status_code in (401, 429):
                    break
                continue
            result = r.json()
            choice = result["choices"][0]
            ok = choice["finish_reason"] == "stop" and json.loads(
                choice["message"]["content"]
            ) == {"days": 7}
            usage = result.get("usage", {})
            report(
                "ok" if ok else "incomplete",
                name,
                int(usage.get("prompt_tokens", 0)),
                int(usage.get("completion_tokens", 0)),
            )
        except (httpx.HTTPError, ValueError, KeyError, TypeError, IndexError):
            report("unchecked", name)
    report("done", len(names))


if (
    __name__ == "__main__"
    and 1798572443 <= time.time() < 1798573343
    and os.getenv("RENDER") == "true"
):
    try:
        with httpx.Client(
            base_url="https://api.openai.com/v1",
            timeout=10,
            headers={"Authorization": "Bearer " + os.environ["OPENAI_API_KEY"]},
        ) as client:
            probe(client)
    except Exception:
        report("unavailable")
