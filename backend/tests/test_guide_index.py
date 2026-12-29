import asyncio
from itertools import combinations
from typing import get_args
from urllib.parse import urlparse
from uuid import UUID, uuid4

import httpx
import numpy as np
import pytest

from app import guides
from app.guide_index import (
    OpenAIEncoder,
    SemanticIndex,
    library,
    normalize,
    rank,
    split_text,
)


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    monkeypatch.delenv("GUIDE_EMBEDDING_MODEL", raising=False)
    guides.cache.clear()
    yield
    guides.cache.clear()


def test_sections_and_source_identity():
    rows = library()
    assert len({UUID(r["chunk_id"]) for _, _, r in rows}) == len(rows) >= 17
    for topic, _, source in rows:
        assert topic in get_args(guides.GuideTopic)
        assert urlparse(source["url"]).hostname in guides.HOSTS
        assert 0 < len(source["excerpt"]) <= 140
    assert list(split_text("첫째. 둘째! 셋째?\n새 문단.", 8)) == [
        "첫째. 둘째!",
        "셋째?",
        "새 문단.",
    ]
    with pytest.raises(ValueError):
        list(split_text("내용을 자르지 않습니다.", 4))


def test_local_sentence_vectors():
    index = SemanticIndex(
        ["계란 달걀 냉장 보관", "누수 건조", "결로 습도", "주방 도마 세척"]
    )
    assert index.docs.shape == (4, 3)
    for scores in index.scores("달걀 보관할 곳"):
        assert np.isfinite(scores).all()
        assert scores.argmax() == 0
    assert all(not s.any() for s in index.scores("XYZ"))


@pytest.mark.parametrize(
    "topic,question,expected",
    [
        ("air", "욕실에 달린 환풍기 효과 있어?", "환풍기"),
        ("board", "주방에서 채소는 비누로 닦아?", "과일과 채소"),
        ("board", "손가락은 몇 초나 씻어야 돼?", "손 씻기"),
        ("storage", "전기가 끊겼는데 냉장실은?", "정전 시"),
        ("egg", "계란 물로 씻어야 해?", "달걀 세척"),
        ("water", "누수 후 얼마나 빨리 말려야 돼?", "건조"),
        ("shelf", "정전됐는데 냉동실이 절반 차 있어", "정전 중"),
    ],
)
def test_ranking(topic, question, expected):
    rows = asyncio.run(rank(question, {topic: []}, {}))
    assert expected in rows[0]["title"]


def test_all_pairs_and_cache_privacy(monkeypatch):
    calls = []
    names = get_args(guides.Topic)

    async def lookup(ctx, name, **args):
        assert name == "search_guides"
        calls.append(args)
        i = args["features"].index(1)
        return {
            "sources": [
                dict(
                    title=names[i],
                    excerpt="근거",
                    url="https://www.epa.gov/",
                    publisher="EPA",
                    chunk_id=str(uuid4()),
                )
            ]
        }

    monkeypatch.setattr(guides.bridge, "call", lookup)

    async def evaluate():
        for a, b in combinations(names, 2):
            rows = await guides.evidence(None, [a, b, a], f"개인질문 {a} {b}", {})
            assert [x["title"] for x in rows] == [a, b]
        assert not await guides.evidence(None, [], "근거 없음", {})

    asyncio.run(evaluate())
    assert len(calls) == 8 and "개인질문" not in str(calls) + str(guides.cache)


def test_citations_are_checked_before_display():
    sources = [library()[0][-1], library()[1][-1]]
    expected = guides.guide_card(sources)
    assert guides.checked_answer("UNKNOWN", sources).state == "needs_input"
    for bad in [
        "[3] 틀린 번호",
        "[1] 누락",
        "[1] 50초\n[2] 내용",
        "[1] https://invalid\n[2] 내용",
        "[0] 음수",
        "[1] 한 줄 [2]",
    ]:
        assert guides.checked_answer(bad, sources) == expected
    good = "[1] 손은 20초 이상 씻어요.\n[2] 채소는 물로 씻어요."
    assert guides.checked_answer(good, sources).message == good


def test_embedding_cache_only_retains_documents(monkeypatch):
    requests = []

    async def post(self, url, *, headers, json):
        requests.append(json["input"])
        assert json["dimensions"] == 256
        data = [
            dict(index=i, embedding=[1.0] * 256)
            for i in reversed(range(len(json["input"])))
        ]
        return httpx.Response(
            200,
            request=httpx.Request("POST", url),
            json={"data": data, "usage": {"prompt_tokens": 10}},
        )

    monkeypatch.setenv("OPENAI_API_KEY", "test")
    monkeypatch.setattr(httpx.AsyncClient, "post", post)
    client = OpenAIEncoder()
    usage = {}

    async def call():
        for q in ("질문1", "질문2"):
            assert np.allclose(await client.scores(q, ["문서"], usage), [1])

    asyncio.run(call())
    assert requests == [["질문1", "문서"], ["질문2"]]
    assert list(client.cache) == ["문서"] and usage["prompt_tokens"] == 20
    with pytest.raises(ValueError):
        normalize([dict(index=0, embedding=[0] * 256)], 1)


def test_embedding_timeout_preserves_ranking(monkeypatch):
    async def timeout(*a, **kw):
        raise TimeoutError

    monkeypatch.setattr(OpenAIEncoder, "scores", timeout)
    monkeypatch.setenv("OPENAI_API_KEY", "test")
    monkeypatch.setenv("GUIDE_EMBEDDING_MODEL", "text-embedding-3-small")
    assert "환풍기" in asyncio.run(rank("환풍기", {"air": []}, {}))[0]["title"]


def test_compound_question_preserves_specific_intents():
    rows = asyncio.run(
        rank("달걀 보관과 욕실 환풍기를 알려줘", {"egg": [], "air": []}, {})
    )
    assert "냉장 위치" in rows[0]["title"] and "환풍기" in rows[1]["title"]


@pytest.mark.parametrize(
    "topic,question,word",
    [
        ("laundry", "실내 건조할 때 빨래 쉰내가 나요", "세탁조"),
        ("defrost", "냉동실에 얼음이 생겨요", "성에"),
        ("moving", "이사 후 전입신고 말고 뭐가 필요해요?", "확정일자"),
        ("housing", "월세 지원을 받고 싶어요", "주거급여"),
    ],
)
def test_corpus_only_topics_use_retrieval_without_changing_db_vectors(
    topic, question, word
):
    assert guides.query([topic]) == ((), ())
    rows = asyncio.run(guides.evidence(None, [topic], question, {}))
    assert word in rows[0]["excerpt"]
    assert len(guides.query(["storage"])[1]) == 8


@pytest.mark.parametrize(
    "question,topic,title",
    [
        ("계란 물로 씻어야 해?", "egg", "달걀 세척"),
        ("달걀은 물세척해도 되나요?", "egg", "달걀 세척"),
        ("창문 결로 어떻게 해?", "window", "창문 결로"),
        ("유리창 물방울 원인", "window", "창문 결로"),
    ],
)
def test_discard_unrelated_shortlist(question, topic, title):
    bad = dict(
        title="누수 뒤 냉장고 보관",
        excerpt="침수된 곳을 말려요.",
        chunk_id="other",
        url="other",
    )
    source = dict(
        title=title, excerpt="유리창 물방울", chunk_id="correct", url="verified"
    )
    rows = asyncio.run(
        rank(question, {topic: [bad, source] if topic == "window" else [bad]}, {})
    )
    assert [s["title"] for s in rows] == [title]


def test_do_not_attach_a_sentence_to_another_document():
    sources = [
        dict(excerpt="작업대와 도구를 씻어요."),
        dict(excerpt="젖은 곳을 말려요."),
    ]
    assert guides.checked_answer(
        "[1] 젖은 곳을 말려요.\n[2] 작업대와 도구를 씻어요.", sources
    ) == guides.guide_card(sources)
