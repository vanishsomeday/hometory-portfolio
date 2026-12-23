"""Consistent job recovery for interrupted model calls."""

from datetime import UTC, datetime, timedelta


async def lookup_job(ctx, key, kind):
    uid, client = ctx
    path = "/rest/v1/jobs"
    filters = {"user_id": f"eq.{uid}", "kind": f"eq.{kind}", "request_key": f"eq.{key}"}

    async def fetch():
        r = await client.get(
            path,
            params={
                **filters,
                "select": "request_hash,status,result,error_code,created_at",
            },
        )
        r.raise_for_status()
        return next(iter(r.json()), None)

    row = await fetch()
    if not row or row["status"] != "running" or not row.get("created_at"):
        return row
    if datetime.now(UTC) - datetime.fromisoformat(row["created_at"]) <= timedelta(
        minutes=2
    ):
        return row
    # A concurrent completion wins if its update committed before this one.
    r = await client.patch(
        path,
        params={**filters, "status": "eq.running"},
        headers={"Prefer": "return=representation"},
        json={
            "status": "failed",
            "error_code": "result_unconfirmed",
            "completed_at": "now",
        },
    )
    r.raise_for_status()
    return next(iter(r.json()), None) or await fetch()
