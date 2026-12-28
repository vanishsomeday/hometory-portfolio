"""Offline retrieval regression using the checked-in PostgreSQL migrations."""

import asyncio
import json
import os
import subprocess
from itertools import combinations
from pathlib import Path
from typing import get_args

from app import guides
from app.guide_index import library, rank

TOPICS = get_args(guides.Topic)


def fetch_cases():
    cases = {
        ",".join(group): guides.query(group)
        for n in [1, 2]
        for group in combinations(TOPICS, n)
    }
    script = Path(__file__).with_name("pgvector.mjs").resolve()
    run = subprocess.run(
        ["node", str(script)],
        input=json.dumps(cases),
        text=True,
        capture_output=True,
        cwd=script.parents[2],
    )
    if run.returncode:
        raise RuntimeError(run.stderr[-1000:])
    data = json.loads(run.stdout)
    labels = {}
    for chunk in data["mapping"]:
        vector = json.loads(chunk["v"])
        labels[chunk["id"]] = TOPICS[vector.index(max(vector))]
    labels.update({row["chunk_id"]: topic for topic, _, row in library()})
    return data["result"], labels


async def evaluate():
    if os.getenv("GUIDE_EMBEDDING_MODEL"):
        raise RuntimeError("Unset GUIDE_EMBEDDING_MODEL for the offline benchmark")
    data, labels = fetch_cases()
    failures = {"before": [], "after": []}
    for key, original in data.items():
        topics = key.split(",")
        question = (
            " 그리고 ".join(guides.TAGS[TOPICS.index(k)][0] for k in topics) + " 알려줘"
        )
        revised = await rank(question, {k: data[k] for k in topics}, {})
        for mode, rows in (("before", original), ("after", revised)):
            if not set(topics) <= {labels[r["chunk_id"]] for r in rows}:
                failures[mode].append(key)
    return failures


if __name__ == "__main__":
    results = asyncio.run(evaluate())
    print("Missing topic coverage:", results)
    if results["after"]:
        raise SystemExit(1)
