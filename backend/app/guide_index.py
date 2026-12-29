"""Server-side text retrieval. Never fit a vocabulary on user questions."""

import asyncio
import json
import math
import os
import re
import unicodedata
from collections import Counter
from functools import lru_cache
from pathlib import Path
from uuid import NAMESPACE_URL, uuid5

import httpx
import numpy as np


def split_text(body: str, limit=140):
    """Respect paragraphs, sentence boundaries and complete safety conditions."""
    if limit < 1:
        raise ValueError("invalid chunk length")
    for paragraph in body.splitlines():
        pending = ""
        for sentence in re.split(r"(?<=[.!?])\s+", paragraph.strip()):
            if not sentence:
                continue
            if len(sentence) > limit:
                raise ValueError("review long sentence before publishing")
            combined = (pending + " " + sentence).strip()
            if len(combined) > limit:
                yield pending
                pending = sentence
            else:
                pending = combined
        if pending:
            yield pending


@lru_cache(maxsize=1)
def documents():
    return json.loads(
        Path(__file__).with_name("guide_corpus.json").read_text(encoding="utf8")
    )


@lru_cache(maxsize=1)
def library():
    entries = []
    for doc in documents():
        for topic, title, aliases, body, *phrases in doc["sections"]:
            # Extra examples are complete phrases, not independently weighted tags.
            aliases = "\n".join([aliases, *phrases])
            for text in split_text(body):
                source = dict(
                    title=title,
                    excerpt=text,
                    publisher=doc["publisher"],
                    url=doc["url"],
                    chunk_id=str(
                        uuid5(NAMESPACE_URL, doc["url"] + "\n" + title + "\n" + text)
                    ),
                )
                entries.append((topic, aliases, source))
    return tuple(entries)


def features(text):
    clean = "".join(
        c for c in unicodedata.normalize("NFC", text).lower() if c.isalnum()
    )
    return Counter(clean[i : i + n] for n in (2, 3) for i in range(len(clean) - n + 1))


class SemanticIndex:
    """Fit character TF-IDF and truncated SVD on a small, fixed public corpus."""

    def __init__(self, texts):
        counts = Counter()
        for text in texts:
            counts.update(features(text).keys())
        self.vocab = {
            term: (i, 1 + math.log((1 + len(texts)) / (1 + df)))
            for i, (term, df) in enumerate(counts.items())
        }
        self.matrix = np.stack([self.vector(t) for t in texts])
        # Work on the smaller document Gram matrix instead of vocabulary x vocabulary.
        values, axes = np.linalg.eigh(self.matrix @ self.matrix.T)
        keep = np.flatnonzero(values > 1e-8)[-max(1, min(64, len(texts) * 3 // 4)) :]
        self.axes = axes[:, keep]
        self.weights = np.sqrt(values[keep])
        docs = self.axes * self.weights
        self.docs = docs / np.maximum(np.linalg.norm(docs, axis=1, keepdims=True), 1e-9)

    def vector(self, text):
        v = np.zeros(len(self.vocab))
        for term, n in features(text).items():
            if term in self.vocab:
                i, idf = self.vocab[term]
                v[i] = (1 + math.log(n)) * idf
        return v / max(np.linalg.norm(v), 1e-9)

    def scores(self, question):
        lexical = self.matrix @ self.vector(question)
        embedding = (lexical @ self.axes) / self.weights
        latent = self.docs @ (embedding / max(np.linalg.norm(embedding), 1e-9))
        return lexical, latent


@lru_cache(maxsize=4)
def fitted(texts):
    return SemanticIndex(texts)


def normalize(rows, count):
    data = sorted(rows, key=lambda row: row["index"])
    if [r["index"] for r in data] != list(range(count)):
        raise ValueError("invalid embedding indices")
    vectors = np.asarray([r["embedding"] for r in data], dtype=float)
    if vectors.shape != (count, 256) or not np.isfinite(vectors).all():
        raise ValueError("invalid embedding shape")
    norms = np.linalg.norm(vectors, axis=1, keepdims=True)
    if np.any(norms < 1e-9):
        raise ValueError("invalid embedding norm")
    return vectors / norms


class OpenAIEncoder:
    """Opt-in neural reranking. Only public document vectors survive a request."""

    def __init__(self):
        self.lock = asyncio.Lock()
        self.cache = {}

    async def scores(self, question, texts, usage):
        async with self.lock:
            missing = list(dict.fromkeys(t for t in texts if t not in self.cache))
            inputs = [question[:400], *missing]
            async with httpx.AsyncClient(timeout=5) as client:
                response = await client.post(
                    "https://api.openai.com/v1/embeddings",
                    headers={"Authorization": "Bearer " + os.environ["OPENAI_API_KEY"]},
                    json={
                        "model": "text-embedding-3-small",
                        "dimensions": 256,
                        "input": inputs,
                    },
                )
                response.raise_for_status()
                payload = response.json()
            usage["prompt_tokens"] = (
                usage.get("prompt_tokens", 0) + payload["usage"]["prompt_tokens"]
            )
            vectors = normalize(payload["data"], len(inputs))
            if len(self.cache) + len(missing) > 128:
                self.cache.clear()
            self.cache.update(zip(missing, vectors[1:].copy(), strict=True))
            return np.stack([self.cache[t] for t in texts]) @ vectors[0]


encoder = OpenAIEncoder()


async def rank(question, groups, usage):
    # A DB shortlist is not evidence of relevance. Score each chunk against
    # the question and retain the best passage for each independent topic.
    candidates = {}
    for topic, rows in groups.items():
        for i, row in enumerate(rows):
            candidates.setdefault(row["chunk_id"], (topic, "", row, i))
    phrase_matches = set()
    for topic, aliases, row in library():
        tags, *phrases = aliases.splitlines()
        if any(phrase.rstrip(".") in question for phrase in phrases):
            phrase_matches.add(row["chunk_id"])
        if topic in groups:
            candidates[row["chunk_id"]] = (topic, tags, row, None)
    items = list(candidates.values())
    texts = tuple(f"{s['title']} {tags} {s['excerpt']}" for _, tags, s, _ in items)
    lexical, semantic = fitted(texts).scores(question)
    if os.getenv("GUIDE_EMBEDDING_MODEL") == "text-embedding-3-small" and os.getenv(
        "OPENAI_API_KEY"
    ):
        try:
            async with asyncio.timeout(6):
                semantic = await encoder.scores(question, texts, usage)
        except (
            httpx.HTTPError,
            TimeoutError,
            ValueError,
            KeyError,
            TypeError,
            IndexError,
        ):
            pass
    buckets = {topic: [] for topic in groups}
    for (topic, tags, source, position), word, sim in zip(
        items, lexical, semantic, strict=True
    ):
        if topic not in buckets:
            continue
        # Longer query terms distinguish e.g. egg storage from egg washing.
        hits = sum(
            len(term) / 2 for term in tags.split() if len(term) > 1 and term in question
        )
        if source["chunk_id"] in phrase_matches:
            hits += 3
        if (
            not hits
            and word < 0.09
            and not (position is not None and sim >= 0.35 and word > 0)
        ):
            continue
        prior = 0.0 if position is None else 0.12 / (1 + position)
        score = prior + 0.5 * word + 0.35 * sim + 0.11 * min(hits, 3)
        # For compound questions, require topic-specific evidence when
        # available. Shared verbs in the excerpt are not independent subjects.
        direct = bool(hits or features(source["title"]) & features(question))
        buckets[topic].append((score, source, direct))
    winners = []
    for rows in buckets.values():
        rows.sort(key=lambda pair: pair[0], reverse=True)
        if rows:
            winners.append(rows[0])
    if any(direct for _, _, direct in winners):
        return [row for _, row, direct in winners if direct]
    winners = [row for _, row, _ in winners]
    return winners
