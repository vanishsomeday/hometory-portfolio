#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'if [ -n "${server_pid:-}" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" || true; fi; rm -f "$work/check"; rmdir "$work"' EXIT
xcrun swiftc ios/Core/HealthClient.swift ios/Features/Home/HomeViewModel.swift ios/Tests/HealthSmoke.swift -o "$work/check"
python -B -m uvicorn --app-dir backend app.main:app --port 18273 --host 127.0.0.1 &
server_pid=$!
for i in {1..60}; do
    kill -0 "$server_pid"
    if curl -fs http://127.0.0.1:18273/health >/dev/null; then
        "$work/check"
        exit 0
    fi
    sleep 0.2
done
exit 1
