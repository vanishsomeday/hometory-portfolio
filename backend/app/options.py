"""Route requests to an output format. The model supplies every menu candidate."""

import re


def compact(text):
    return "".join((text or "").split()).rstrip("?!~.")


def meal_method(text):
    """Use the last non-negated dining method; cancellation clears the old one."""
    method = None
    for hit in re.finditer(
        r"배달|시켜먹|시킬(?=래|까|게|거|$)|시키(?=자|고|지|려|는|기|$)|시켜(?=줘|볼|먹|$)|집에서(?:요리|해먹)|직접(?:요리|해먹|만들)|해먹|요리할",
        text,
    ):
        before, after = text[: hit.start()], text[hit.end() :]
        if (
            hit[0].startswith("시")
            and before
            and not re.search(
                "배달|먹|메뉴|뭐|음식|점심|저녁|아침|야식|주문|안$|못$", before
            )
        ):
            continue
        denied = before.endswith(("안", "못")) or re.match(
            r"(?:은|는|을|로)?(?:말고|빼고|없이|안|싫|그만|취소|됐|하지마|지마|지말|지않)",
            after,
        )
        if denied:
            method = "cancel"
        elif hit[0].startswith(("배달", "시")):
            method = "delivery"
        else:
            method = "cook"
    return method


def decide(text, history):
    if not text or text.startswith(("안배고", "배고프지않")):
        return None
    if re.search("보관법|세척법|보관방법|교차오염|해동법|식중독", text):
        return None
    if re.search("아까|이전|전에", text) and re.search(
        "뭐였|뭐더라|뭘골랐|뭐골랐|기억나|뭐라고했", text
    ):
        return None
    if re.search("먹어도", text):
        return "advice"
    if re.search(
        "얼마썼|먹었|지출|재고조회|주문내역|장보기목록|소비기한|유통기한", text
    ):
        return None
    last = history[-1] if history else None
    if (
        last
        and (last.selected or last.choices)
        and re.search(
            r"^([1-4]번|첫번째|두번째|그걸로|그거로|선택한|이걸로|그대로)|요청사항|순서대로|어떻게(해|만들|주문)|자세히|이유|왜",
            text,
        )
        and not re.search("빼고|말고|제외|다른", text)
    ):
        return None
    method = meal_method(text)
    if method == "cancel":
        return None
    if method and not re.search("맛집|배송|택배|배달비|언제와|시켜줘야|배달원", text):
        return method
    # Continuations inherit the meal mode only within the active topic.
    for turn in reversed(history):
        if turn.kind == "chat" and meal_method(compact(turn.question)) == "cancel":
            break
        if turn.kind != "chat":
            last = turn
            break
        if not (
            related(turn.question) or re.search("왜|자세히|주문|[1-4]번", turn.question)
        ):
            break
    meal = re.search(
        "먹|식사|간식|야식|반찬|메뉴|레시피|요리|식단|밥|음식|냉장고|냉털|끼니|브런치|안주|재료|재고|(?:아침|점심|저녁)(?:추천|뭐먹|메뉴)",
        text,
    )
    wants = re.search(
        "추천|뭐|무엇|어떤|만들|고르|뽑아|제안|할까|가능|골라|먹을|먹고싶|먹지|뭘|정해|메뉴좀|레시피|비교|해줄래",
        text,
    )
    hungry = re.search("배고파|배고프|출출|점메추|저메추|냉털|로뭘만들|로뭐만들", text)
    if (
        last
        and last.kind in ("delivery", "recipe", "meal_selection")
        and not re.search(
            "청소|산책|일정|날씨|세탁|보관|가계부|조리법|만드는법|설명|몇번|뭐있|어디서|맛집",
            text,
        )
    ):
        if re.search("집에서|재료로|레시피", text):
            return "cook"
        if (meal and wants) or re.search(
            "걸로|매운|맵지|국물|더싼|저렴|비싼|원(이하|안|미만)|다른|빼고|제외|말고|채식|없이|없는",
            text,
        ):
            return "delivery" if last.kind == "delivery" else "cook"
    if hungry or (meal and wants and not re.search("뭐있|뭐가있|맛집", text)):
        return "cook"
    if re.search(
        "추천|선택|골라|비교|할까|뭐하지|어느|어떤|고민|살까|뭐가좋|어디부터", text
    ):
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
        "맛집|음식점|식당|산책말고|산책안|산책은됐|날씨(?!.*(?:상관없|무관|신경쓰지))|산책후|산책하고먹|산책준비물|산책할때|산책의효과",
        text,
    ):
        return None
    if "날씨" in text and not re.search("루트|경로|코스", text):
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
            ("activity", r"일정|계획표|영화|공부|취미|[0-9]+시(?:에|쯤).*뭐하"),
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


def time_slots(body, history=None):
    """Calculate requested intervals from user-supplied times only."""
    text = body.message or ""
    step = re.search(r"(\d+)\s*분씩", text)
    if not step or not re.search("나눠|나누|계획|순서|일정|시간표|루틴", text):
        return []
    width = int(step[1])
    for q in [text] + [
        t.question
        for t in reversed(active_history(body) if history is None else history)
    ]:
        found = re.search(r"(\d+)\s*분(?!\s*씩)", q)
        if found:
            total = int(found[1])
            if not width or not width < total <= 12 * width:
                return []
            return [(i, min(i + width, total)) for i in range(0, total, width)]
    return []
