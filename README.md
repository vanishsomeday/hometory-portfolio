# AI Team5

iPhone에서 영수증을 확인하고 지출과 재고를 함께 기록하는 생활 관리 앱입니다. 현재는 팀 계정 로그인, 세션 복구, 질문과 답변 스트리밍, 식사 선택 카드와 모델 작업 결과 재조회를 지원합니다. 앱은 화면을 먼저 표시하고 FastAPI의 `GET /health` 응답을 확인합니다. 상태 확인 자체는 DB와 AI를 호출하지 않습니다.

## 개발 실행

Python 3.11과 uv로 서버를 실행합니다.

```sh
cd backend
uv sync --locked --python 3.11
uv run uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Xcode에서 `ios/Team5.xcodeproj`를 열고 Team5를 iPhone 시뮬레이터에서 실행합니다. 실기기와 시뮬레이터 모두 https://ai-team5-api.onrender.com 에 연결합니다. 개인 기기 빌드는 Xcode에서 서명 팀과 앱 식별자를 지정합니다. Debug 시뮬레이터는 계정 메뉴에서 로컬 서버로 전환할 수 있습니다. Debug에서는 신뢰하는 개발 서버의 HTTPS 기본 주소를 Run 환경변수 `TEAM5_API_URL`로 지정할 수 있습니다. 세션은 서버별로 iOS 키체인에 저장합니다.

관리자가 미리 만든 팀 계정으로 로그인합니다. 기본 서버의 Debug 빌드에서는 ‘시연 계정 이메일 입력’으로 이메일만 채울 수 있습니다. 최초 로그인과 로그아웃 후에는 해당 계정의 비밀번호가 필요합니다. 로그인 후 앱을 다시 열면 기기 키체인의 세션으로 인증을 갱신합니다. ‘오늘 뭐 먹지?’를 선택하면 모델 호출 없이 요리와 배달 선택을 확인할 수 있습니다. 자유 질문은 외부 모델로 전송되므로 개인 정보나 키를 입력하지 마세요. 입력창을 누르면 키보드가 열립니다. 입력창 오른쪽 마이크를 누르면 한국어 음성 입력이 시작됩니다. 처음에는 마이크와 음성 인식 권한을 허용하세요. 정지 버튼을 누르거나 입력창을 눌러 수정한 뒤 직접 전송합니다. 기기 내 인식을 지원하지 않으면 음성이 Apple로 전송될 수 있습니다. 앱은 음성 파일을 저장하지 않습니다.

첫 연결은 최대 90초 동안 응답을 기다립니다. 실패하면 ‘다시 연결’을 누릅니다. 서버가 반환할 데이터는 [공통 예시](contracts/examples/health.json)를 따릅니다. API 키, 세션, 실제 영수증을 커밋하지 않습니다.

## 검증

저장소 루트에서 실행합니다. 마지막 명령은 Xcode가 있는 Mac에서 임시 서버와 Swift 클라이언트를 연결합니다.

```sh
(cd backend && uv run --locked ruff check && uv run --locked ruff format --check && uv run --locked pytest -q)
PATH="$PWD/backend/.venv/bin:$PATH" bash ios/Tests/smoke.sh
```

Docker 빌드 컨텍스트는 `backend/`입니다. GitHub Actions의 Verify backend는 수동 실행하며 배포하지 않습니다. 후속 개발은 기능별 브랜치와 검토를 거쳐 main에 병합합니다.

[구조와 구현 현황](docs/development.md)

## 서버 구성

[인증·채팅 API](docs/api.md)는 서버 환경변수 `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`를 사용합니다. 모델 연결 시 `OPENAI_API_KEY`와 `OPENAI_MODEL`을 설정합니다. 테스트는 외부 계정과 모델을 호출하지 않습니다. 스키마는 `supabase/migrations`에서 관리합니다. Render Free는 backend를 루트로 Dockerfile을 빌드하며 자동 배포는 꺼져 있습니다.
