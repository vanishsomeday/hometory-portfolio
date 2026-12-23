# AI Team5

iPhone에서 영수증을 확인하고 지출과 재고를 함께 기록하는 생활 관리 앱입니다. 현재 구현 범위는 첫 연결과 재시도입니다. 앱은 화면을 먼저 표시하고 FastAPI의 `GET /health` 응답을 확인합니다. DB와 AI는 호출하지 않습니다.

## 개발 실행

Python 3.11과 uv로 서버를 실행합니다.

```sh
cd backend
uv sync --locked --python 3.11
uv run uvicorn app.main:app --host 127.0.0.1 --port 8000
```

Xcode에서 `ios/Team5.xcodeproj`를 열고 Team5를 iPhone 시뮬레이터에서 실행합니다. Debug 시뮬레이터의 기본 주소는 http://127.0.0.1:8000 입니다. 실제 기기에서는 서명 팀과 고유한 앱 식별자를 지정하고 Run 환경변수 `TEAM5_API_URL`에 HTTPS 서버 기본 주소를 설정합니다. 배포용 주소는 아직 없습니다.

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
