FROM ghcr.io/astral-sh/uv:0.14.0 AS uv
FROM python:3.11-slim
COPY --from=uv /uv /usr/local/bin/uv
WORKDIR /service
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-cache --compile-bytecode
COPY app ./app
USER 65534
CMD ["sh", "-c", ".venv/bin/python app/probe_once.py & exec .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
