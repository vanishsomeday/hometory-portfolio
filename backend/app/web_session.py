"""Browser-only session transport. iOS keeps using /auth and its Keychain."""

from fastapi import APIRouter, Depends, HTTPException, Request, Response

from . import session

COOKIE = "__Secure-chagok-session"
PATH = "/web/session"


def browser(request: Request):
    # Cross-origin forms cannot supply this header. CORS is not enabled.
    if (
        request.headers.get("X-Chagok-Web") != "1"
        or request.headers.get("Sec-Fetch-Site", "same-origin") != "same-origin"
    ):
        raise HTTPException(403, "same_origin_required")


router = APIRouter(prefix=PATH, dependencies=[Depends(browser)])


def issue(response: Response, credentials: session.Session):
    response.set_cookie(
        COOKIE,
        credentials.refresh_token,
        max_age=30 * 86400,
        path=PATH,
        secure=True,
        httponly=True,
        samesite="strict",
    )
    return {
        "access_token": credentials.access_token,
        "expires_in": credentials.expires_in,
    }


def clear(response: Response):
    response.delete_cookie(
        COOKIE, path=PATH, secure=True, httponly=True, samesite="strict"
    )


@router.post("/login")
async def login(body: session.Login, response: Response):
    return issue(response, await session.login(body))


@router.post("/restore")
async def restore(request: Request, response: Response):
    token = request.cookies.get(COOKIE)
    if not token:
        return Response(status_code=204)
    try:
        credentials = await session.exchange("refresh_token", {"refresh_token": token})
    except HTTPException as error:
        if error.status_code not in (401, 403):
            raise
        expired = Response(status_code=401)
        clear(expired)
        return expired
    return issue(response, credentials)


@router.post("/logout")
async def logout():
    response = Response(status_code=204)
    clear(response)
    return response
