# 전체 구조와 개발 현황

아래는 설계 목표입니다. 첫 버전에서 연결된 경로는 iOS와 FastAPI 사이의 서버 상태 조회입니다.

```mermaid
flowchart TD
  App["iOS · SwiftUI + UIKit · 기능별 MVVM"] -->|인증| Auth[Supabase Auth]
  App -->|REST · SSE · 작업 상태| API["Render Free · Docker · FastAPI"]
  API --> Modules[채팅 · 영수증 · 재고 · 가계부]
  Modules -->|사용자 확인 후 일괄 저장| DB[(Supabase PostgreSQL)]
  Modules --> Harness[AI 판단 · Python 검증 및 실행]
  Harness --> AI[대화 및 사진 판독 모델 미정]
  Harness --> Memory[사용자별 다층 기억]
  Harness --> RAG[생활 지식 키워드 및 조건부 벡터 검색]
  Memory --> DB
  RAG --> DB
  Harness -->|stdio| Tools[조회 전용 MCP]
  Tools --> Sources[시세 · 제철 · 레시피 · TMAP]
  Tools -->|사용자 범위 조회| DB
```

## 2026-12-23

서버 절전 후 첫 요청의 지연을 화면 진입과 분리했다. 서버는 캐시하지 않는 상태 응답을 제공하고 앱은 응답 코드와 규격 버전을 검사한다. Python 테스트 2건, Ruff, iOS 시뮬레이터 대상 빌드, macOS에서 Swift와 FastAPI 간 HTTP 연결 및 재시도 검사를 통과했다.

## 미해결 과제와 완료 기준

- [ ] Docker 이미지와 Render 절전 복귀를 확인한다. 실제 iPhone에서 HTTPS 첫 요청과 재시도가 성공해야 한다.
- [ ] 테스트 계정의 로그인과 세션 복구를 구현한다. 다른 사용자의 초안이나 거래를 조회할 수 없어야 한다.
- [ ] 구매 확정 트랜잭션을 구현한다. 같은 요청을 두 번 보내도 8,000원 거래 한 건, 계란 10개, 두부 1모만 기록되어야 한다. 중간 실패 시 모두 롤백한다.
- [ ] AI 모델과 사용량 상한을 결정한 뒤 사진 판독, 채팅 스트림, 작업 ID 복구를 연동한다. 모델 선정 전에는 예시 응답으로 검증한다.

## 02~05단계 서버

- Supabase에 앱 테이블 20개와 계정별 RLS를 적용했다. 계정 자격 증명은 저장소에서 관리하지 않는다.
- 로그인과 세션 갱신·로그아웃, 모델의 SSE 응답, 식사 선택 카드, 요청 ID별 결과 재조회와 일일 제한을 추가했다.
- [API 계약](api.md)과 모의 서버 테스트로 접근 제한·잘못된 입력·중복 요청을 검증한다.
- 이후 거래 원자성, 보존 기간, 서버 재시작 때 중단된 작업의 만료 처리를 검증한다.
