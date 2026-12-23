import asyncio
import json
from pathlib import Path

from httpx import ASGITransport, AsyncClient

from app.main import app


def request(method):
    async def run():
        async with AsyncClient(
            transport=ASGITransport(app=app), base_url="http://test"
        ) as client:
            return await client.request(method, "/health")

    return asyncio.run(run())


def test_health_contract():
    path = Path(__file__).resolve().parents[2] / "contracts/examples/health.json"
    response = request("GET")
    assert response.status_code == 200
    assert response.json() == json.loads(path.read_text())
    assert response.headers["cache-control"] == "no-store"


def test_health_is_read_only():
    assert request("POST").status_code == 405
