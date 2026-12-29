"""Review suggestions, never convert the count or rewrite a stored lot."""

import re


def plain_name(name):
    compact = "".join(name.casefold().split())
    return re.sub(r"\d+(?:\.\d+)?(?:kg|g|ml|l|그램|리터)$", "", compact)


GROUPS = {
    "모": "두부 연두부 손두부 판두부 찌개두부 부침두부 도토리묵 청포묵 메밀묵 묵",
    "팩": "우유 흰우유 저지방우유 멸균우유 두유 생크림 주스 딸기 블루베리 순두부",
    "개": "계란 달걀 생계란 생달걀 유정란 양파 감자 고구마 당근 오이 애호박 단호박 호박 무 토마토 파프리카 피망 가지 사과 배 귤 오렌지 키위 레몬 복숭아 아보카도 즉석밥 햇반 참외, 자몽, 라임, 망고, 자두, 단감, 홍시, 컵라면",
    "단": "대파 쪽파 부추 시금치 미나리 열무",
    "묶음": "깻잎",
    "포기": "배추 알배추 얼갈이배추 봄동",
    "통": "양배추 양상추 수박 멜론 마늘",
    "봉": "라면 소면 국수 콩나물 숙주 팽이버섯 새송이버섯 식빵 만두 냉동만두 설탕 밀가루",
    "병": "간장 진간장 국간장 식초 참기름 들기름 올리브유 식용유 생수",
    "캔": "참치캔 옥수수캔 꽁치캔, 고등어캔, 골뱅이캔",
    "마리": "고등어 생닭 닭 새우 갈치 삼치 꽁치 조기 굴비 도미 광어 우럭 민어 가자미 임연수어 장어 연어 전어 병어 오징어 문어 낙지 주꾸미 꽃게 대게 랍스터 오리 생오리 영계 토종닭",
    "송이": "바나나 포도 거봉 청포도 적포도 샤인머스캣 머루포도 캠벨포도",
}
DEFAULT = {name: unit for unit, names in GROUPS.items() for name in names.split()}
COUNT = re.compile(
    r"(\d+(?:\.\d+)?)\s*(밀리리터|리터|킬로그램|그램|kg|ml|g|l|묶음|마리|송이|포기|봉지|개|모|팩|알|판|망|통|병|봉|단|장|캔|포|박스|상자|줄|구)",
    re.I,
)
ALIASES = {
    "구": "개",
    "밀리리터": "mL",
    "리터": "L",
    "킬로그램": "kg",
    "그램": "g",
    "ml": "mL",
    "l": "L",
    "kg": "kg",
    "g": "g",
}


def suggestion(name, unit, quantity=None, original=None):
    if unit and unit != "모":
        return unit
    clean = "".join((name or "").split())
    if original and quantity is not None:
        matches = {
            ALIASES.get(u.lower(), u)
            for n, u in COUNT.findall(original)
            if float(n) == quantity and u != "모"
        }
        if len(matches) == 1:
            return matches.pop()
    if clean.endswith(("두부", "도토리묵", "청포묵", "메밀묵")) and clean != "순두부":
        return "모"
    return DEFAULT.get(clean)


def annotate(item):
    if item.get("unit") == "모":
        hint = suggestion(item.get("name"), "모")
        if hint != "모":
            return item | {"unit_hint": hint or ""}
    return item
