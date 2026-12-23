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

SSE는 progress, text_delta, component, completed 순이다. 실패 시 error로 안내한다. 클라이언트는 텍스트를 이어 붙이고 최종 component로 대체한다. 허용된 버튼은 cook, delivery다. 단순 식사 선택과 버튼 안내는 모델이나 작업 테이블을 사용하지 않는다.

모델 작업에는 호출 전 예약한 요청 ID를 사용한다. 동일 요청의 재전송은 이미 저장된 응답을 반환하고 요청 내용이 바뀌면 409를 반환한다. 서버가 종료되면 running이 남을 수 있어 자동 재호출하지 않는다. 작업 결과는 개인 데이터이며 원문 질문 대신 해시를 보관한다. 응답 보존 기간은 추가 결정이 필요하다.

## 비용과 권한

강사 제공 OpenAI 연결만 사용한다. 계정별 서울 시간 기준 하루 10회, 질문 400자, 출력 300토큰, 자동 재시도 0회다. 두 테스트 계정 기준 하루 최대 20회다. 모델과 키는 Render 환경변수로 관리한다. 호출 기록은 참고용이며 청구의 근거는 제공사 사용량이다. Gemini로 자동 전환하지 않는다.

Supabase의 public 테이블 20개에 RLS를 적용한다. 인증 사용자는 자신이 소유한 데이터를 조회하고 본인의 채팅 작업 및 사용량만 제한적으로 입력한다. 거래·재고 저장은 06단계에서 검증된 트랜잭션으로 추가한다. 마이그레이션은 supabase/migrations에 시간순으로 보관한다. 이미 적용한 파일을 다시 실행하지 않는다.
