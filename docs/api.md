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

SSE는 progress, text_delta, component, completed 순이다. 실패 시 error로 안내한다. 클라이언트는 텍스트를 이어 붙이고 최종 component로 대체한다. 허용된 버튼은 cook, delivery다. 식사 선택 화면에는 이번 주 식비를 표시한다. cook과 delivery는 후보가 포함된 카드를 반환한다. X-Local-Only가 true이면 모델이 필요한 요청은 호출 전 409로 종료한다.

모델 작업에는 호출 전 예약한 요청 ID를 사용한다. 동일 요청의 재전송은 이미 저장된 응답을 반환하고 요청 내용이 바뀌면 409를 반환한다. 서버가 종료되면 running이 남을 수 있어 자동 재호출하지 않는다. 작업 결과는 개인 데이터이며 원문 질문 대신 해시를 보관한다. 응답 보존 기간은 추가 결정이 필요하다.

## 비용과 권한

강사 제공 OpenAI 연결만 사용한다. 시연·개발 두 테스트 계정에는 앱 자체 일일 호출 횟수 제한이 없다. 그 외 계정은 서울 시간 기준 사진과 채팅 합산 하루 10회다. 질문 400자, 일반 채팅·배달 출력 300토큰, 요리 추천 출력 700토큰, 사진 출력 2,400토큰, 자동 재시도 0회다. 제공사 할당량과 속도 제한은 그대로 적용되며, 테스트 계정의 일일 사용량과 비용에 앱 자체 상한은 없다. 모델과 키는 Render 환경변수로 관리한다. 호출 기록은 참고용이며 청구의 근거는 제공사 사용량이다. Gemini로 자동 전환하지 않는다.

Supabase의 public 테이블 20개에 RLS를 적용한다. 인증 사용자는 자신이 소유한 데이터를 조회하고 본인의 채팅 작업 및 사용량만 제한적으로 입력한다. 거래·재고 저장은 팀 권한과 로그인 계정을 확인하는 트랜잭션 RPC로만 수행한다. 마이그레이션은 supabase/migrations에 시간순으로 보관한다. 이미 적용한 파일을 다시 실행하지 않는다.

## 식사와 구매

| 요청 | 동작 |
|---|---|
| GET /food | 본인 재고 최대 300건, 최근 지출 30건, 서울 월요일 기준 주간 식비, 취향, 최근 7일 미확정 분석 ID |
| POST /food/preferences | likes, avoid, tools와 weekly를 교체한다. 빈 객체로 기억을 지운다. |
| POST /food/use | lot, amount, request_id로 사용량을 기록한다. 잔량을 초과할 수 없다. |
| POST /receipts | request_id와 base64 jpeg(최대 280만 자)를 받아 분석 작업을 예약한다. |
| GET /receipts/{key} | running, completed, failed와 분석 결과를 반환한다. 2분을 넘긴 미완료 작업은 실패로 표시한다. |
| POST /receipts/{key}/dismiss | 복구 목록에서 제외한다. 원본 작업 삭제와 다르다. |
| POST /receipts/confirm | request_id, merchant, day, total, items를 검증하고 지출과 선택한 재고를 일괄 저장한다. |

품목은 name, quantity, unit, amount, food, stock, location과 선택 필드 original을 사용한다. 할인 후 행 합계는 원 단위이고 수량은 소수 셋째 자리까지 허용한다. 최대 30행이다. 직접 입력은 새 UUID, 사진은 분석 UUID를 사용한다. 같은 ID의 다른 내용은 거절한다. 동일 영수증을 다른 UUID로 촬영한 경우에는 별도 거래가 될 수 있다. 식사 추천에는 최근 재고 최대 30건과 명시적으로 저장한 취향, 주간 잔액을 제공한다.

## 질문별 선택 카드

추천과 비교는 중간 text_delta 없이 완성된 component를 보낸다. data.options는 서로 다른 label을 가진 2개 또는 4개의 항목이다. 요리는 각 항목의 recipe에 title, minutes, available, extra, prepare, cook, finish를 넣는다. 배달과 일반 비교의 항목에는 detail을 담는다. 탭은 해당 대화의 항목을 화면에 표시하기만 한다. 이전 단일 data.recipe도 읽을 수 있다.

새 요리·배달 추천 요청마다 get_inventory로 현재 계정의 재고와 취향, 조리도구, 주간 식비 정보를 조회한다. 모델이 한 번에 메뉴 수와 내용을 결정한다. first와 second는 필수이고 more는 null 또는 두 항목이다. 서버가 중복과 형식 오류를 거절하고 기존 data.options 배열로 변환한다. 같은 요청 ID의 재전송은 기존 결과를 반환한다. 자동 재시도와 고정 메뉴 대체는 없다. 후보 선택과 전환은 네트워크 요청이나 재고 변경을 발생시키지 않는다.

## 근거와 도구

POST /chat은 생활 안내에 type=guide를 사용한다. sources 배열은 검색 결과 최대 2개로 구성된다. 각 항목은 chunk_id, publisher, title, url, excerpt를 담는다. excerpt는 기관 문서의 한국어 요약이다. 생성 작업은 답변과 출처를 같은 작업 결과에 보관한다. 짧은 주제 조회는 작업을 생성하지 않는다. 근거가 부족하면 needs_input으로 추가 정보를 요청한다.

서버가 get_inventory, get_budget, search_guides만 stdio로 호출한다. 사용자 인증 후 공통 지식의 태그와 주제 가중치에 한해 최대 128개 검색 결과를 5분간 재사용한다. 요청 원문과 개인 데이터는 검색 캐시에 넣지 않는다. 도구 연결 및 조회 오류는 503을 반환한다. 거래, 사용량 차감, 취향 저장은 기존 경로를 유지한다.
