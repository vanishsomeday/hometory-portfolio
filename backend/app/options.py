"""Route requests to an output format. The model supplies every menu candidate."""

import re


def classify(body):
    if body.action:
        return body.action
    text = "".join((body.message or "").split()).rstrip("?!~.")
    if text.startswith(("안배고", "배고프지않")):
        return None
    meal = re.search(
        "먹|식사|아침|점심|저녁|간식|야식|반찬|메뉴|레시피|요리|냉장고|식단|밥|음식|배달|시켜|냉털|끼니|브런치|안주|재고|재료",
        text,
    )
    wants = re.search(
        "추천|뭐|무엇|어떤|만들|고르|해먹|먹기|뽑아|제안|할까|가능|골라|시키|시킬|시켜|먹을만|할수있|먹을까|먹고싶|먹을래|먹을지|먹지|뭘|정해|메뉴좀|레시피|비교|해줄래",
        text,
    )
    hungry = re.search(
        "배고파|배고프|출출|점메추|저메추|집에서요리|해먹을|만들어먹|로뭘만들|로뭐만들|로만들수있는|로뭐해",
        text,
    )
    if re.search("보관법|세척법|보관방법|교차오염|해동법|식중독", text):
        return None
    if (hungry or (meal and wants)) and not re.search(
        "얼마썼|먹었|지출|재고조회|장보기목록|먹어도|소비기한|유통기한|식중독", text
    ):
        if re.search("뭐있|뭐가있", text) and not re.search(
            "먹|요리|메뉴|레시피|만들|추천", text
        ):
            return None
        if re.search("배달|시켜|시키|시킬", text) and not re.search(
            "배달말고|배달없이|배달빼고", text
        ):
            return "delivery"
        return "cook"
    if re.search(
        "추천|선택|골라|비교|어떻게|할까|뭐하지|어느|어떤|알려줘|방법|고민|살까|뭐가좋|어디부터",
        text,
    ) or (body.message or "").endswith("?"):
        return "advice"
    return None


def walk_request(body):
    if body.action:
        return None
    raw = (body.message or "").strip(" .?!")
    text = "".join(raw.split())
    text = re.sub(
        r"([한두세네])시간", lambda m: str("한두세네".index(m[1]) + 1) + "시간", text
    )
    previous = body.history[-1] if body.history else None
    follow = previous and previous.kind == "walk"
    minutes = re.search(r"(?:(\d{1,2})시간)?(?:(\d{1,3})분)", text)
    hours = re.search(r"(\d{1,2})시간(반)?", text)
    start = re.search(
        r"(?:^|출발지[는:]?\s*|출발은\s*)([가-힣a-zA-Z0-9 ]{1,45}?)(?:에서|부터|으로 출발| 출발)",
        raw,
    )
    place = re.search(
        r"([가-힣A-Za-z0-9]+(?:역|공원|시청|광장|학교|정류장|도서관|아파트)(?:\s*\d+번\s*출구)?)",
        raw,
    )
    if re.search(
        "산책말고|산책안|산책은됐|날씨|산책후|산책하고먹|산책준비물|산책할때|산책의효과",
        text,
    ):
        return None
    requested = re.search(
        "산책|걷기코스|도보(경로|코스|루트)|걸을만한|걷기좋은|걸을곳", text
    )
    if not requested and not (
        follow
        and (
            re.fullmatch(
                r"(?:그럼|그러면|아니|이번엔|대신|왕복|한|약|딱)*\d+(?:시간|분)(?:반|\d+분)?(?:으로|정도|만|쯤)?(?:해줘|바꿔줘|걸을래|걸을게|걷자|걷고싶어|걷고싶은데|할래|하자|갈래)?",
                text,
            )
            or (
                (place or start or "현재위치" in text)
                and not re.search("맛집|배달|먹|식사|버스|지하철|주차|요리", text)
            )
            or re.search("더짧게|더길게|다른코스|다른경로|다른루트", text)
        )
    ):
        return None
    target = previous.minutes if follow and previous.minutes else 30
    if minutes:
        target = int(minutes[1] or 0) * 60 + int(minutes[2])
    elif hours:
        target = int(hours[1]) * 60 + (30 if hours[2] else 0)
    elif "반시간" in text:
        target = 30
    elif "더짧게" in text:
        target = max(5, target - 10)
    elif "더길게" in text:
        target = min(240, target + 10)
    origin = place[1] if place else start[1].strip() if start else ""
    if (
        origin in ("집", "여기", "근처", "집근처", "집 근처", "현재 위치")
        or "현재위치" in text
    ):
        origin = ""
    return {"minutes": max(5, min(240, target)), "origin": origin[:100]}


def active_history(body):
    """Keep earlier topics available for explicit recall, not as active instructions."""
    turns = body.history
    current = body.message or ""
    if re.search("아까|이전|전에 말|다시 돌아|앞에서", current):
        return turns
    start = 0
    topic = None
    for i, q in enumerate([t.question for t in turns] + [current]):
        compact = "".join(q.split())
        if re.search(r"^(다른질문|주제변경|새로운질문|그건됐고)", compact):
            start = i
            topic = None
        if re.search("그걸|그거|이걸|이거|그중|그럼|대신|말고|[1-4]번", compact[:6]):
            continue
        domains = set()
        for name, pattern in (
            ("meal", "배달|요리|냉장고|메뉴|식비|먹고싶|밥|음식|레시피|주문요청"),
            ("house", "청소|세탁|빨래|정리정돈|욕실|화장실"),
            ("walk", "산책|걷기코스|도보경로"),
            ("money", "가계부|월세|공과금|관리비"),
        ):
            if re.search(pattern, compact):
                domains.add(name)
        if len(domains) == 1:
            new = domains.pop()
            if (
                topic
                and topic != new
                and not re.search("같이|이어서|끝나고|다음에|관련|하면서", compact)
            ):
                start = i
            topic = new
    return turns[start:]


def route(body):
    if body.action:
        return body.action
    if walk_request(body):
        return "walk"
    text = "".join((body.message or "").split()).rstrip("?!~.")
    base = classify(body)
    if re.search("보관법|세척법|교차오염|해동법|식중독|먹어도", text):
        return base
    if re.search("배달말고|배달빼고|배달없이|집에서요리|직접해먹|직접만들어먹", text):
        return "cook"
    if re.search(
        "배달시킬|배달시키|배달로먹|배달로해|^배달(로)?$|시켜먹", text
    ) and not re.search("얼마|지출|주문내역|싫|안시|말까말", text):
        return "delivery"
    history = active_history(body)
    if not history:
        return base
    if re.search("아까|이전|전에", text) and re.search(
        "뭐였|뭐더라|뭘골랐|뭐골랐|기억나|뭐라고했", text
    ):
        return None
    last = history[-1]
    if (
        (last.selected or last.choices)
        and re.search(
            r"^([1-4]번|첫번째|두번째|그걸로|그거로|선택한|이걸로|그대로)|요청사항|순서대로|어떻게(해|만들|주문)|자세히|이유|왜",
            text,
        )
        and not re.search("빼고|말고|제외|다른", text)
    ):
        return None
    for turn in reversed(history):
        if turn.kind != "chat":
            last = turn
            break
        if not (
            related(turn.question) or re.search("왜|자세히|주문|[1-4]번", turn.question)
        ):
            break
    if last.kind in ("delivery", "recipe", "meal_selection") and not re.search(
        "청소|산책|일정|날씨|세탁|보관|가계부|얼마썼|재고조회|먹었|어떻게만들|조리법|만드는법|왜|이유|자세히|설명|몇번|뭐있|어디서|어떻게주문",
        text,
    ):
        if re.search("배달|시켜|시키|시킬", text):
            return "delivery"
        if re.search("집에서|해먹|직접요리|요리할|재료로|레시피", text):
            return "cook"
        if base == "cook" or re.search(
            "면으로|면종류|덜매운|매운|맵지|덜맵|면요리|국물|매콤|더싼|저렴|비싼|원(이하|안|미만)|다른(거|걸|메뉴)|빼고|제외|말고|한식|중식|일식|양식|채식|시원한|따뜻한",
            text,
        ):
            return "delivery" if last.kind == "delivery" else "cook"
    return base


def related(text):
    return bool(
        re.search(
            "그거|그걸|그중|그럼|그건|이거|아까|첫째|둘째|번째|번은|번으로|저거|거기|대신|다시|더 |또 |어떻게|얼마",
            text,
        )
    )


def guide_followup(text):
    return related(text) or bool(
        re.match("왜|며칠|얼마나|언제|어디|그래서|다른 방법|그러면", text)
    )


def time_slots(body):
    """Calculate requested intervals from user-supplied times only."""
    text = body.message or ""
    step = re.search(r"(\d+)\s*분씩", text)
    if not step or not re.search("나눠|나누|계획|순서|일정|시간표|루틴", text):
        return []
    width = int(step[1])
    for q in [text] + [t.question for t in reversed(active_history(body))]:
        found = re.search(r"(\d+)\s*분(?!\s*씩)", q)
        if found:
            total = int(found[1])
            if not width or not width < total <= 12 * width:
                return []
            return [(i, min(i + width, total)) for i in range(0, total, width)]
    return []


def restricted_delivery(body):
    return bool(
        re.search(
            "빼고|제외|없이|없는|안매|맵지|못먹", "".join((body.message or "").split())
        )
    )


def noodles_only(body):
    for q in [body.message or ""] + [
        t.question for t in reversed(active_history(body)) if t.kind == "delivery"
    ]:
        text = "".join(q.split())
        if re.search(
            "면(요리)?(말고|빼|제외|싫|대신)|밥으로|밥도|밥이나|면이나|면또는|면과밥|면이랑밥",
            text,
        ):
            return False
        if re.search("면요리|면종류|면으로|국수|파스타", text):
            return True
    return False
