import asyncio

import httpx

from app import ingredient_photos as art
from app.main import app


def test_photos(monkeypatch):
    calls = []

    def handle(req):
        calls.append(req.url.host)
        if req.url.host == "en.wikipedia.org":
            assert req.url.params["titles"] == "Milk|Onion"
            pages = [
                dict(
                    title=name,
                    pageimage=name + ".jpg",
                    thumbnail={
                        "source": f"https://{host}/wikipedia/commons/thumb/{name}.jpg"
                    },
                )
                for name, host in [
                    ("Milk", "upload.wikimedia.org"),
                    ("Onion", "untrusted.invalid"),
                ]
            ]
        else:
            assert req.url.params["titles"] == "File:Milk.jpg"
            pages = [
                dict(
                    title="File:Milk.jpg",
                    imageinfo=[
                        dict(
                            extmetadata={
                                "Artist": {"value": "<b>Lee</b>"},
                                "LicenseShortName": {"value": "CC BY-SA 4.0"},
                            }
                        )
                    ],
                )
            ]
        return httpx.Response(200, json={"query": {"pages": pages}})

    async def run():
        async with httpx.AsyncClient(
            transport=httpx.ASGITransport(app=app), base_url="http://test"
        ) as client:
            assert (
                await client.post("/food/photos", json={"names": ["우유"]})
            ).status_code == 401
        factory = httpx.AsyncClient
        monkeypatch.setattr(art, "cache", {})
        monkeypatch.setattr(
            httpx,
            "AsyncClient",
            lambda **kw: factory(transport=httpx.MockTransport(handle)),
        )
        for _ in range(2):
            result = await art.photos(
                art.PhotoRequest(names=["우유 1L", "흰우유", "양파", "개인 메모"]), None
            )
            assert set(result) == {"우유 1L", "흰우유"}
            assert result["흰우유"]["credit"] == "Lee · CC BY-SA 4.0"
        assert calls == ["en.wikipedia.org", "commons.wikimedia.org"]

    asyncio.run(run())
