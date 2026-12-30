# API v1

기본 주소는 https://ai-team5-api.onrender.com 이다. 인증 응답은 캐싱하지 않는다.

| 요청 | 입력과 동작 |
|---|---|
| GET /health | 프로세스 상태만 확인한다. |
| POST /auth/login | 사전 등록한 email, password로 Supabase 세션을 받는다. |
| POST /auth/refresh | refresh_token으로 토큰 쌍을 교체한다. |
| GET /me | 검증한 사용자 ID를 반환한다. |
| POST /auth/logout | 현재 세션의 갱신 권한을 취소한다. 이미 발급된 접근 토큰은 만료까지 유효할 수 있다. |
| POST /chat | UUID request_id와 message 또는 action 중 하나를 전송한다. |
| GET /jobs/{request_id} | 본인에게 속한 모델 작업의 상태와 완료 결과를 조회한다. |

로그인과 갱신, 상태 확인 외에는 Bearer 접근 토큰을 보낸다. 서버에서 Supabase 사용자와 관리자가 지정한 team5 권한을 확인한다.

## 이벤트

SSE는 progress, 선택적 plan(작업명과 model/button 구분), 선택적 tool(성공한 계정·제철 조회명), 선택적 text_delta, component, completed 순이다. 실패 시 error로 안내한다. 클라이언트는 텍스트를 이어 붙이고 최종 component로 대체한다. 식사 선택 버튼은 cook, clear_fridge다. 냉장노트의 clear_fridge는 기한을 고려해 보유 재료를 조회하고 추천한다. /food의 stock은 revision, purchased_at, opened_at, expiry_date와 날짜 계산이 가능한 경우 check_date, estimated, days_left를 포함한다. 식사 선택 단축 명령에는 이번 주 식비를 표시한다. 명확한 메뉴 요청은 cook으로 진행한다. ‘배고파’처럼 모호한 경우 meal_selection에서 cook과 clear_fridge를 제시한다. cook과 clear_fridge는 후보가 포함된 카드를 반환한다. X-Local-Only가 true이면 모델이 필요한 요청은 호출 전 409로 종료한다.

모델 작업에는 호출 전 예약한 요청 ID를 사용한다. 동일 요청의 재전송은 이미 저장된 응답을 반환하고 요청 내용이 바뀌면 409를 반환한다. 서버가 종료되면 running이 남을 수 있어 자동 재호출하지 않는다. jobs에는 요청 해시와 작업 결과를 보관한다. 웹 대화 원문과 답변은 아래 별도 계정 기록에 저장한다. 대화방 정리 시 연결된 웹 채팅 작업의 응답 본문도 비우고 요청 해시와 사용량 기록은 남긴다.

## 비용과 권한

강사 제공 OpenAI 연결만 사용한다. 시연·개발 두 테스트 계정에는 앱 자체 일일 호출 횟수 제한이 없다. 그 외 계정은 서울 시간 기준 사진과 채팅 합산 하루 10회다. 질문 400자, 의도와 직접 답변을 함께 생성하는 Decision 출력 700토큰, 근거 설명 출력 300토큰, 요리 추천 출력 최대 1,500토큰, 시간 계획 출력 700토큰, 사진 출력 2,400토큰, 자동 재시도 0회다. 제공사 할당량과 속도 제한은 그대로 적용되며, 테스트 계정의 일일 사용량과 비용에 앱 자체 상한은 없다. 모델과 키는 Render 환경변수로 관리한다. 호출 기록은 참고용이며 청구의 근거는 제공사 사용량이다. Gemini로 자동 전환하지 않는다.

Supabase의 public 테이블 20개에 RLS를 적용한다. 인증 사용자는 자신이 소유한 데이터를 조회하고 본인의 채팅 작업 및 사용량만 제한적으로 입력한다. 거래·재고 저장은 팀 권한과 로그인 계정을 확인하는 트랜잭션 RPC로만 수행한다. 마이그레이션은 supabase/migrations에 시간순으로 보관한다. 이미 적용한 파일을 다시 실행하지 않는다.

## 식사와 구매

| 요청 | 동작 |
|---|---|
| GET /food | 본인 재고 최대 300건, 최근 지출 30건, 서울 월요일 기준 주간 식비, 취향, 최근 7일 미확정 분석 ID |
| POST /food/preferences | likes, avoid, tools와 weekly를 교체한다. 빈 객체로 수동 식사 설정만 지운다. |
| POST /food/stock | lot, revision, request_id, expected, quantity, unit, purchased_at, opened_at, expiry_date를 받아 남은 수량과 날짜를 교정한다. 성공한 request_id가 다음 revision이다. 날짜 생략은 해당 날짜를 지운다. 충돌 시 409를 반환한다. |
| POST /food/use | lot, amount, request_id로 사용량을 기록한다. 잔량을 초과할 수 없다. |
| POST /receipts | request_id와 base64 jpeg(최대 280만 자)를 받아 분석 작업을 예약한다. |
| GET /receipts/{key} | running, completed, failed와 분석 결과를 반환한다. 2분을 넘긴 미완료 작업은 실패로 표시한다. |
| POST /receipts/{key}/dismiss | 복구 목록에서 제외한다. 원본 작업 삭제와 다르다. |
| POST /receipts/confirm | request_id, merchant, day, total, items를 검증하고 지출과 선택한 재고를 일괄 저장한다. |

품목은 name, quantity, unit, amount, food, stock, location과 선택 필드 original을 사용한다. 할인 후 행 합계는 원 단위이고 수량은 소수 셋째 자리까지 허용한다. 최대 30행이다. 직접 입력은 새 UUID, 사진은 분석 UUID를 사용한다. 같은 ID의 다른 내용은 거절한다. 동일 영수증을 다른 UUID로 촬영한 경우에는 별도 거래가 될 수 있다. 식사 추천에는 최근 재고 최대 30건과 명시적으로 저장한 취향, 주간 잔액을 제공한다.

## 질문별 선택 카드

일반 추천과 지정 요리는 MenuRecipe의 재료와 조리 단계 형식을 공유한다. 모델은 ingredients에 한 가지 재료 목록을 작성하고, 요청하지 않은 변형이 남았는지를 unrequested_variation에 표시한다. 서버는 모델이 변형으로 표시한 후보를 제외한 뒤 유효 재고로 available과 extra를 분류한다. 지정 요리의 핵심 재료 검증과 기기용 응답 형식은 유지한다. 추가 모델 호출은 없다.

일반 추천의 RecommendedRecipe에는 한국어 설명인 title과 별도 통용명인 common_name을 받는다. 모델이 통용명을 확신하지 못하면 null을 보낸다. 서버는 설명 중복을 먼저 검사하고 label과 recipe.title에 같은 통용명(설명)을 넣는다. 별도 이름이 없거나 중복되거나 합쳐서 50자를 넘으면 설명만 쓴다. 기존 대화의 선택 기록은 변환하지 않는다.

요리 추천은 완성된 component를 보낸다. 일반 답변에 비교 선택지가 붙으면 안내 문장은 먼저 표시될 수 있고 선택지는 최종 component에서만 읽는다. data.options는 서로 다른 label을 가진 2개 또는 4개의 항목이다. 요리는 각 항목의 recipe에 title, minutes, available, extra, steps(2~8단계)를 넣는다. 이전 앱을 위해 prepare, cook, finish도 함께 보낸다. 메뉴명에는 제품 형태를 생략하고 재료에 필요한 분량을 적는다. 일반 비교의 항목에는 detail을 담는다.

지정 요리의 경우 모델이 현재 질문이나 관련 대화에서 요리명과 핵심 재료를 추출한다. 서버는 요리명이 현재 발화 또는 관련 요리 질문·선택에 있는지 확인한다. 재고 목록을 첨부하지 않고 단일 레시피를 생성한 뒤 제목, 재료 목록과 조리 단계의 핵심 재료, 기피 조건을 확인한다. 핵심 재료가 불명확하거나 대조에 실패하면 needs_input을 반환한다. 이 검사는 두 모델 응답 사이의 일관성을 검사하며 요리의 진위를 보장하지 않는다. 통과하면 options를 생략하고 기존 data.recipe에 단일 레시피를 반환한다. message에는 재료 기준의 가능 여부와 부족한 품목을 안내한다. 웹과 iPhone 모두 available을 굵게, extra를 보통 굵기로 표시한다. 서버는 모델이 만든 재료 이름을 분량 문자열로 합치기 전에 get_inventory의 수량이 양수이고 기한이 지나지 않은 품목과 대조한다. 이름의 공백과 중량·용량 접미사를 정규화하고 달걀과 계란을 같은 품목으로 본다. 간장에는 진간장과 양조간장도 허용한다. 분량 충족과 섭취 가능 여부를 판정하지 않는다. 탭은 해당 대화의 항목을 화면에 표시하기만 한다. 이전 단일 data.recipe도 읽을 수 있다.

요리 추천은 get_inventory로 재고와 취향을 조회한다. data.constraints는 이전 조건을 전달하는 선택 필드로 history에도 같은 이름으로 최대 8개, 항목당 60자까지 보낸다. 조건과 선택 기록은 참고용이며 실제 주문을 실행하지 않는다. 웹은 저장된 레시피 선택명과 카드에서 재료 및 분량을 복원해 history.selected에 최대 450자로 보낸다.

웹에서 일반 상담 중 추가 선택이 필요하면 type=chat, state=needs_input, data.options에 label만 있는 2~4개 항목을 보낸다. 누른 문구는 일반 message로 전송한다. 기존 comparison의 detail과 recipe의 상세 보기는 추가 질문 없이 열린다. 대화방 헤더가 없는 클라이언트에는 추가 질문의 후보를 텍스트로 함께 보낸다. 출력 한도 도달은 output_limit, 응답 미완료는 incomplete, 형식 검증 실패는 invalid_model_output으로 구분한다.

## 근거와 도구

POST /chat에서 자연어 질문을 모델이 살림과 무관하다고 분류하면 내부 작업 out_of_scope를 사용한다. 이때 생성문과 선택지, 기억 후보는 버리고 text_delta 없이 고정된 지원 범위 안내를 type=chat으로 보낸다. 일반 생활 답변은 기존처럼 스트리밍한다.

인증된 GET /web/equipment는 계정 기억과 지원 항목 그룹, 저장 한도를 반환한다. POST /web/equipment는 name과 이전 상태 previous 및 새 상태 state를 받는다. 상태는 있음, 없음 또는 null(미등록)이다. 동시 변경은 409, 허용되지 않은 항목이나 한도 초과는 422로 거절한다. 웹과 iPhone은 POST /web/equipment/batch에 같은 형식의 changes 배열을 보내 변경한 항목을 한 번에 저장한다. 한 항목이라도 이전 상태가 다르면 전체 변경을 거절한다. 중복 이름은 허용하지 않는다. 이 요청들은 AI를 호출하지 않는다.

GET /web/memory는 로그인한 웹 세션의 get_chat_profile 결과를 이름과 상태의 객체로 반환한다. 비로그인 요청은 401이며 응답을 캐시하지 않는다.

POST /chat의 내부 계획에서 recall_selection은 최근 대화의 선택 기록을 확인한다. suggest_takeout은 조건 배열과 길이가 일치하고 모든 값이 참인 후보만 남겨 두 개면 comparison, 하나 이하면 일반 답변으로 전달한다. 후보가 많으면 앞의 두 개를 쓴다. 요리 생성이 실패해도 지정 요리는 type=recipe, state=needs_input으로 남겨 다음 분량 요청에서 참조한다. 웹은 recipe.stock_note가 있으면 기한 경과로 제외된 재료를 표시한다. 전체 재고 응답은 check_date, expiry_type, estimated가 있을 때 기한의 종류와 남은 기간을 함께 표시한다.

POST /chat은 생활 안내에 type=guide를 사용한다. laundry, moving, housing, defrost는 서버 코퍼스에서만 검색해 기존 DB 주제와 인덱스 규격을 유지한다. sources는 질문과 연관된 주제당 최대 1개씩 총 8개까지 반환한다. 여러 근거는 번호를 붙여 직접 표시한다. 단일 근거의 설명 생성이 실패하거나 제한 시간을 넘기면 해당 근거를 그대로 사용한다. 답변의 [n]은 배열의 n번째 근거다. 생성문은 전송 전에 인용 번호와 수치, 출처 누락 등을 검사하고 실패하면 번호를 붙인 근거 요약으로 대체한다. 문장의 의미 일치까지 보장하지 않는다.

서버는 기본적으로 로컬 TF-IDF와 LSA를 사용한다. GUIDE_EMBEDDING_MODEL=text-embedding-3-small 설정과 OPENAI_API_KEY가 함께 있을 때만 별도 과금될 수 있는 임베딩 요청을 사용한다. 오류 시 로컬 검색으로 복귀한다.

sources의 각 항목은 chunk_id, publisher, title, url, excerpt를 담는다. excerpt는 기관 문서의 한국어 요약이다. 생성 작업은 답변과 출처를 같은 작업 결과에 보관한다. 간단한 자료 조회는 GPT가 주제를 고른 뒤 추가 생성 없이 근거를 표시한다. 근거가 부족하면 needs_input으로 추가 정보를 요청한다.

서버가 get_inventory, get_budget, search_guides와 아래 외부 조회 도구 세 개를 stdio로 호출한다. 사용자 인증 후 공통 지식의 태그와 주제 가중치에 한해 최대 128개 검색 결과를 5분간 재사용한다. 요청 원문과 개인 데이터는 검색 캐시에 넣지 않는다. 일반 조회의 도구 연결 오류는 503을 반환한다. 채팅 스트림 시작 후 도구 오류는 error 이벤트로 반환한다. 거래, 사용량 차감, 취향 저장은 기존 경로를 유지한다.

## 외부 조회 계약

팀 인증이 필요하다. 공통 응답은 status(ok, empty, unconfigured, unavailable), items, 조회일 day(선택, 한국 날짜)로 구성한다. 실패하면 빈 배열을 반환한다. 사용자별 결과는 공유하거나 DB에 쓰지 않는다.

- GET /external/month → get_monthly_foods. 농사로 월별 공개 목록에서 재료명을 중복 제거하고 첫 후보의 이름과 월을 공공데이터포털 allbaroFoodMonth/foodList에 보내 일치 여부를 확인한다. 나머지 후보의 출처는 농사로 목록이다. confirmed는 직접 검증된 항목만 담는다. 포털 확인이 실패한 경우 snapshot과 농사로 목록 기준일 as_of를 반환한다. 월별 공개 목록만 프로세스 메모리에 보관하고 계정의 최신 재고와 이름이 일치하는 항목을 응답에서 제외한다.
- POST /external/price → get_retail_prices. day(YYYY-MM-DD), region(조사 도시), name, 선택값 category(100~600 부류 코드)·variety·grade, grams(총중량), amount(할인 후 총액)를 받는다. 공공데이터포털 periodRetail/price에 도시, 구매일과 이전 7일의 날짜 조건을 전달한다. 분류는 지정한 경우에만 요청한다. 품종·등급을 생략하면 해당 품목의 조합별로 variety와 grade가 붙은 후보를 돌려준다. 서로 다른 등급의 가격을 섞지 않는다. 페이지당 1,000건으로 전체 응답을 확인한다. 공개 조회 결과는 한국 날짜가 바뀌면 재사용하지 않는다. 동일 조건의 g·kg 상품에 대해 기관이 제공한 kg 환산가를 시장별로 모아 중앙값 reference, 결제 단가 paid, 총액 차액 difference, 차이율 percent, 실제 기준일 day를 반환한다.
- POST /chat에 request_id, action=cook, seasonal_ingredient를 보내면 대화 이력 없이 재료별 요리를 추천한다. 재료명은 농사로 월별 목록에 있는 값만 허용한다. 서버는 식사 방식 선택 및 의도 분류를 건너뛰며 최신 재고와 취향을 조회한다.
- find_recipes는 제철 재료 선택 시 해당 재료명으로, 일반 요리 대화에서 모델이 자료를 요청하면 대표 재고명으로 COOKRCP01을 조회한다. 지정 메뉴는 공백을 제외한 한글 1~20자의 요리명만 RCP_NM으로 조회하고 이름이 일치하는 결과만 참고한다. 최대 세 건의 메뉴명, 재료, 조리 방식을 참고 정보로 제공하며 레시피를 저장하지 않는다. 키가 없거나 조회가 실패하면 기존 AI 추천을 유지한다.

## 대화 맥락

POST /chat의 history는 선택 사항이다. 오래된 순으로 최대 8개 문답을 보내며 각 항목은 question, answer, kind, choices(최대 4개), selected(선택한 내용)를 담는다. 이전 기록은 참고 자료로만 사용한다. 새 대화는 history를 생략한다.

## 읽기 전용 질문 및 복구

재고·냉장고·냉장노트 단축 명령은 모델 호출 없이 인증된 get_inventory를 한 번 실행한다. inventory 카드에 품목과 수량을 표시하고 actions는 빈 배열로 보낸다. 재고가 없으면 빈 상태를 안내한다. 식비, 가계부, 이번 주 식비, 식사 선택 단축 명령도 모델 없이 처리한다. 자연어 조회는 Decision 한 번으로 해석하며 사용량에 포함한다. list_inventory는 전체 목록, get_inventory와 get_expiry는 질문의 inventory_items와 관련 문답 번호를 대조한 구매 건별 조회다. 품목명이 누락되면 되묻는다. 이전 재고·기한 안내·확인 카드의 답변 원문은 해석 요청에 넣지 않는다. inventory와 guide에서 data.constraints에 표시된 소비기한 경과·추정 기한 경과·확인일 경과 중 화면에 나온 종류만 담는다. 다음 문답의 history에서 이 세 값만 검증해 expiry_notices로 전달한다. 이전 안내는 대화 해석에만 쓰고 현재 재고나 실제 섭취 여부의 근거로 쓰지 않는다. stock_proposal은 같은 Decision의 changes를 검증해 확인 카드만 만든다. 이번 주 남은 기한 조회는 get_inventory에서 한국 시간 기준 오늘부터 일요일까지의 항목을 찾는다. 장보기 전 재고와 재구매를 함께 묻는 경우 get_inventory와 get_restock을 사용한다. 금액과 수량은 서버에서 직접 표시한다. 예산 초과액은 양수로 표시한다. 재고 차감 amount는 소수점 이하 세 자리까지의 양수다. /jobs/{key} 조회 시 시작 후 2분이 지난 running 작업은 해당 사용자·요청·작업 종류와 running 상태가 모두 일치할 때 DB에 failed와 result_unconfirmed를 기록하며 자동으로 같은 요청을 재실행하지 않는다.

## 재료 등록과 날짜

인증된 POST /food/estimates는 name, location 객체 배열을 1~30개 받아 같은 순서의 days 배열을 반환한다. 0은 당일 확인을 뜻한다. 웹과 서버는 /static/storage.json의 보관 장소별 기준을 공유한다. 웹은 영수증의 day에 품목별 상한을 적용한 storage_days를 더하며 구매일 수정 시 자동 날짜만 갱신한다. POST /receipts/confirm에 expiry_date와 expiry_type을 함께 전달한다. label은 사용자 입력, estimate는 추정, check는 확인 권장일이다. 수량만 수정하면 기존 구분을 유지한다. DB 변경을 먼저 적용한다.

## 웹

GET / 및 /static/ 아래 전용 자산은 공개한다. GET /web/home은 앱과 동일한 인증을 사용한다. q는 앞뒤 공백을 제거한 뒤 품목명 부분 문자열을 검색하며 short=true는 지출을 최근 3건으로 줄인다. 브라우저는 품목 검색어를 서버로 보내지 않고 탭 메모리 안에서 필터링한다. 인증된 응답에는 stock, ledger, weekly, spent, remaining 및 확인할 영수증의 pending ID를 포함한다. 재고에는 수정을 위한 id, revision, 구매일, 개봉일, 소비기한이 포함된다. 미설정 예산의 remaining은 null이다.

OCI 웹은 첫 화면에서 POST /web/session/restore에 X-Presentation: start를 보낸다. 일반 세션이나 일회용 링크 세션이 우선이다. 단일 프로세스가 지정 계정의 임시 인증을 별도로 받은 경우에만 브라우저별 접근 키를 발급한다. 외부 인증 서비스 토큰은 서버 안에서 갱신한다. 로그아웃은 해당 접근 키만 폐기하며 2026년 12월 31일 18시(한국 시간)부터 만료된 키로 보낸 요청은 401로 거절한다. 재시작하면 다시 활성화해야 한다.

웹 시연용 POST /web/session/demo-link는 팀 계정 이메일과 비밀번호를 검증해 일회용 code와 expires_in(최대 900초)을 반환한다. 웹은 /#demo= 뒤에 코드를 붙이고, 열 때 주소에서 제거한 뒤 POST /web/session/demo에 JSON으로 code를 보낸다. 기존 세션이 있으면 409, 만료 또는 사용한 코드면 401이다. 시연 브라우저는 세션 쿠키로만 복구하며 원래 액세스 토큰의 유효기간을 연장하지 않는다. 단일 서버 프로세스의 메모리에만 보관하므로 재시작하면 새 링크가 필요하다.

웹 로그인은 POST /web/session/login, 복구는 POST /web/session/restore를 사용한다. 갱신 토큰은 Secure, HttpOnly, SameSite=Strict 쿠키로 /web/session 경로에서만 전송한다. 웹 요청은 X-Chagok-Web 헤더가 필요하다. 로그아웃은 POST /web/session/logout으로 쿠키를 지우고 POST /auth/logout으로 해당 세션을 종료한다. iOS의 /auth 계약은 유지한다. 브라우저에서도 /receipts, /receipts/{key}, /receipts/confirm, /food/stock을 동일하게 사용한다.

### 웹 대화 복원

`20261229140958_web_conversation_history.sql`은 기존 conversations와 messages를 사용한다. 웹이 POST /chat에 X-Conversation-Id(UUID)를 보내면 완료된 단축 명령과 모델 응답을 사용자 질문·답변 쌍으로 저장한다. 메시지 ID에 요청 ID를 사용해 중복을 방지한다. 저장에 실패해도 답변은 반환하고 component에 history_saved=false를 표시한다. 헤더가 없는 클라이언트에는 적용하지 않는다.

인증된 GET /web/history/threads는 현재 계정의 웹 대화방을 마지막 문답 순으로 최대 100개 반환한다. 저장 시 계정별로 직렬화하며 100개를 넘긴 가장 오래된 웹 대화방부터 정리한다. 방을 열어 보기만 해서는 순서가 바뀌지 않는다. 계정의 생활 기억과 냉장노트는 유지된다.

인증된 POST /web/history/remove는 thread(UUID) 하나만 받는다. 20261230092000_remove_web_thread.sql 적용 후 사용한다. 로그인 계정의 해당 방에서 web_v1 문답과 일치하는 작업 결과만 지우고 재시도 시에도 true를 반환한다. 다른 계정의 방 존재 여부를 알리지 않는다. 재고·지출·생활 기억과 사용량 기록을 유지한다.

GET /web/history는 thread가 있으면 한 방, 생략하면 전체 토리로그에서 문답을 최대 100개씩 읽는다. 각 페이지의 turns는 시간순이며 before가 있으면 이를 다음 요청의 before에 넘긴다. 방을 복원할 때는 이전 페이지를 모두 이어 붙인다. POST /web/history/choice는 thread, request_id, selected를 받아 해당 답변이 제공한 선택지만 갱신한다. 브라우저는 대화 원문을 탭 저장소에 쓰지 않고 계정별로 선택한 대화 ID만 기억한다. 재고·지출 확인 카드는 다시 실행하지 않는다. 실제 모델에 전달하는 문맥은 최근 최대 8문답이다.

## 생활 기능 추가 경로

모두 기존 Bearer 인증을 사용한다. 재고와 지출에는 20261228000100_workflows.sql이 필요하다.

| POST | 계약 |
|---|---|
| /photos/inspect | kind는 fridge, package, issue 중 하나이며 jpeg는 Base64 문자열이다. 재료 후보 items 또는 생활 문제 observation만 반환한다. |
| /food/batch | request_id와 items 1~30개를 보낸다. use는 lot, revision, expected가 필요하다. 같은 요청 번호와 같은 내용은 한 번만 반영한다. |
| /expenses/period | first_day와 last_day를 포함해 거래와 품목을 반환한다. 두 날짜 차이는 0~366일이다. |
| /expenses/revise | 지출 품목명까지 수정할 때 사용한다. 전체 품목과 edit_id가 필요하며 revise_expense가 거래 수정과 이름 변경을 한 트랜잭션에서 처리한다. 20261228000200_revise_expense.sql 적용 후 사용한다. |
| /expenses/edit | id, edit_id, merchant, day, fixed와 전체 lines를 보내면 금액을 재계산한다. 재고 변동은 없다. |

대화의 stock_proposal 결과는 confirmation 카드의 data.changes에 담긴다. 저장하려면 검토한 수량을 별도로 확정해야 한다. 충돌은 409, 잘못된 수량은 422를 반환한다.

## 재료 사진과 답변 표시

- 로그인한 클라이언트가 재고를 읽은 뒤 `POST /food/photos`에 `{"names":["우유 1L","양파"]}`를 보낸다. 한 번에 1~50개다. 응답은 입력한 이름을 키로 하고 사진 주소 `url`, Commons 파일 설명 주소 `source`, 저작자 및 이용 조건 `credit`을 값으로 담는다. 지원하지 않는 이름이나 조회에 실패한 항목은 생략한다.
- 서버는 사전에 등록된 영문 항목명만 Wikipedia PageImages에 전달하고 Commons에서 저작자와 이용 조건을 확인한다. 캐시에 없는 항목은 묶음당 최대 두 번 조회하며 결과는 프로세스에서 24시간, 누락은 10분간 보관한다. 기기는 사진 주소로 직접 접속하므로 이미지 서버에 IP와 요청한 사진 주소가 전달된다. 재고 저장과 별개로 처리한다.
- `POST /chat`에서 도구가 필요 없는 질문은 기존 모델 요청 한 번으로 답변을 생성한다. SSE의 `text_delta`에서 `text`만 이어 붙인다. 생성이 끝나면 `component`로 교체한다. 연결이 끊기거나 오류가 나면 중간 답변을 완료된 기록으로 저장하지 않는다. 생활 안내는 인용 검사 이후, 재고 변경 확인은 전체 카드가 도착한 뒤 표시한다.

## 단위와 대화 응답

- /food와 /web/home의 unit_hint는 이전에 ‘모’로 기록한 재고의 표시용 추정 단위다. 빈 문자열은 단위 미확인, null 또는 생략은 저장된 단위 사용을 뜻한다. 재고 수량 수정과 차감에는 원본 unit과 revision을 유지한다.
- /chat은 답변이 질문과 일치하거나 비어 있으면 질문을 대신 출력하지 않는다. 선택지가 있으면 선택 안내를 표시하고, 답변을 만들 수 없으면 오류를 반환한다. 다시 보내기는 사용자 요청으로만 실행한다.

### 가계·생활 질문

특정 품목의 잔량 조회는 모델이 추출한 inventory_items를 현재 질문과 대조하고 food_home에서 해당 계정의 구매분만 골라 inventory로 반환한다. 수량 0은 제외하며 미보유 품목을 따로 알린다. 조회한 구매 내역은 모델에 전달하지 않는다.

저장된 expiry_date는 원본이며 check_date는 화면과 추천에 쓰는 계산 결과다. 냉장 품목의 estimate는 구매일에 기본 보관 일수를 더한 날짜를 넘기지 않는다. 더 이른 추정일은 유지한다. 기본 기간이 없고 구매일부터 365일을 초과한 자동 추정은 구매일 기준 확인 대상으로 분류한다. check는 구매 당일 확인이며 label에는 추정 기간 상한을 적용하지 않는다.

재료의 섭취 가능 여부를 묻는 /chat 요청은 food_home의 남은 구매분에서 냉장노트와 동일한 check_date와 days_left를 읽어 guide로 반환한다. 구매일 오름차순으로 정렬한 뒤 처음 5건을 보여 준다. 같은 날은 등록이 오래된 순서이며 구매일 미상은 뒤에 둔다. 개봉일과 기한은 상태 표시용이다. 웹 구매분 목록과 사용량 확인안도 같은 순서로 구성한다. 확인일과 추정일은 실제 섭취 가능 여부를 보장하지 않는다.

자연어 지출 조회는 한 번의 Decision에서 ledger로 처리한다. total과 compare의 period는 day·week·month 중 한 단위와 현재 기준 offset(현재 0, 직전 -1)을 담는다. 서버는 서울 날짜를 기준으로 해당 일, 월요일부터 일요일까지의 주, 달력 월의 양 끝 날짜를 계산한다. 현재 기간은 오늘까지, 직전 기간과의 비교는 같은 경과 일수까지만 집계한다. 종료된 기간끼리는 전체를 비교한다. 기간이 없거나 미래이면 계정 기록을 읽지 않고 기간을 다시 묻는다.

expense_period는 인증된 계정의 결제일을 기준으로 양 끝 날짜를 포함한다. food가 참이면 식비로 등록한 품목만 합산하고, delivery는 식비 중 배달로 추정한 금액과 비중을 보여 준다. balance는 이번 주 식비 잔액일 때만 get_budget으로 연결한다. 기존 단축 명령과 /chat의 budget 카드 형식은 유지한다.

인증된 /chat에서 영수증과 지출 초안은 receipt, 주간 식재료 기한 조회는 checklist로 반환한다. data.expense가 있으면 day, name, amount, food로 초안을 만들고 stock=false로 시작한다. 저장은 확인 후 기존 /receipts/confirm만 사용한다. data.lookup은 week이며 주간 구간은 한국 시간 start와 end를 포함한다. 개인 일정은 조회하지 않는다. 생활 안내·지출 합계 등 서버에서 계산한 결과는 component로 전달한다.


## 계정별 대화 기억

`POST /chat`의 요청 형식은 그대로다. 모델 작업을 예약한 뒤 인증된 읽기 전용 MCP 도구 `get_chat_profile`로 현재 조건을 읽는다. MCP 시작 중에는 같은 RPC와 필드 검사를 사용한다. 프로필은 다른 계정과 공유하거나 외부 시세·레시피 검색에 보내지 않는다.

- LLM의 Decision이 현재 발화에서 facts(name, state, quote)를 함께 제안한다. API는 대상과 상태의 허용 목록, 원문 구절, 일시적 조건과 부정 표현을 검토한다. 한 번에 4개, 계정당 24개까지다. 기억 추출용 모델 호출을 추가하지 않는다.
- 전용 RPC 적용 후 기존 memories 테이블에서 household/chat_v1만 갱신한다. 이관 전에는 함수 미등록(PGRST202)에 한해 meal_v1 내부 _chat_v1을 이용한다. 동일 프로세스에서 계정별 저장을 직렬화하며 수동 취향과 식사 API 응답에서 기억 필드를 분리한다. 권한 오류나 장애에 대해서는 대체 쓰기를 하지 않는다. 로그인 계정은 JWT로 결정하며 RPC replace_chat_profile은 동시 변경 시 덮어쓰지 않는다. 저장 결과는 최종 component에서 확인한다. 일반 대화는 text_delta를 계속 사용한다.
- 요리는 재고와 수동 취향에 조리 관련 기억을 더한다. 생활 안내 생성은 검색한 근거와 집 조건을 구분하며 인용을 검증한다. 모델에 보내는 정보는 원래 질문과 최근 대화 외에 해당 경로의 프로필을 포함한다.
- ‘기억 보여줘’와 ‘오븐 기억 지워줘’, ‘기억 전부 지워줘’는 모델 없이 처리한다. 삭제 요청은 재전송 방지를 위해 채팅 작업으로 예약한다. 대화 기억 삭제가 기존 작업 결과나 토리로그까지 지우지는 않는다.

## 웹과 iPhone의 장보기 예보

- 인증된 `GET /food/restock`과 장보기 예보 채팅은 읽기 전용 MCP 도구 `get_restock`을 사용한다. 서버 준비 중에는 동일한 계정과 계산으로 직접 조회한다. 응답은 추천 근거를 담은 `suggestions` 배열의 `name`과 `reason`, 목록과 보류 품목을 담은 문자열 배열 `shopping`과 `hidden`이다. 원본 영수증과 구매 이력은 전송하지 않는다.
- 최근 180일의 거래 품목이 연결된 구매분을 최대 1,000건 조회한다. 이름과 구매일로 묶고 최근 최대 6개 간격의 중앙값을 주기로 사용한다. 구매일이 3개 미만이거나 마지막 구매 후 주기의 70% 미만, 3주기 초과 또는 90일 초과이면 제외한다. 재고가 남아 있으면 단위가 일치하고 구매량 중앙값의 30% 이하일 때만 후보로 삼는다. 재고 조회 한도 300건에 도달하면 추천을 생략한다.
- 빈도 25점, 주기 도달률 25점, 재고 부족도 30점, 구매 간격의 규칙성 15점, 선호 5점으로 순위를 매긴다. 설정이나 대화에서 기피로 기록된 동일 품목을 제외한다.
- 인증된 `POST /food/restock`은 `name`과 `action`을 받는다. `list`는 목록에 추가, `later`는 한국 날짜 기준 오늘 포함 7일 보류, `mute`는 계속 보류, `remove`는 목록 또는 보류에서 해제한다. 성공하면 true를 반환한다. 기존 meal_v1의 전용 항목에 계정별로 보관하며 저장 한도 초과는 409다. 지출과 재고는 변경하지 않는다.
- iPhone 살림지갑도 `GET /web/expenses/month`와 `POST /web/budgets`를 사용한다. 예산을 비우면 해당 키를 null로 보낸다. 캘린더는 `POST /expenses/period`의 월별 내역에서 날짜별 금액을 합산한다.

웹의 GET /me는 user_id와 display_name을 반환한다. POST /web/display-name은 name 한 필드만 받으며 앞뒤 공백을 제거하고 빈 문자열로 기본 이름을 복원한다. 로그인한 사용자 본인의 Supabase 사용자 메타데이터 중 hometory_name만 편집한다. 표시 이름은 인증이나 접근 권한 판단에 사용하지 않는다.

iPhone은 OCI 웹과 동일한 GET /me 및 POST /web/display-name을 사용한다. 앱은 키체인 세션으로 인증하고 웹의 자동 접속 권한은 가져오지 않는다. 표시 이름이 null이면 기기의 기존 이름을 보존하고 빈 문자열이면 기본 이름으로 복원한다.
