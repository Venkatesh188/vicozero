#!/bin/bash
# End-to-end check with all network access blocked by the macOS sandbox.
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
offline() { sandbox-exec -p '(version 1)(allow default)(deny network*)' "$@"; }
fail() { echo "FAIL: $1"; exit 1; }

offline curl -s -m 5 https://example.com >/dev/null && fail "network was not blocked"

say -o "$T/speech.aiff" "Hello team, um, the meeting is on Monday. Please review the budget before then."
got=$(offline ./SayFeather.app/Contents/MacOS/SayFeather --transcribe "$T/speech.aiff")
echo "$got"
[[ "$got" == *"meeting is on Monday"*"review the budget"* ]] || fail "wrong transcript"
[[ "$got" != *... ]] || fail "trailing ellipsis"

say -o "$T/silence.aiff" "[[slnc 2000]]"
got=$(offline ./SayFeather.app/Contents/MacOS/SayFeather --transcribe "$T/silence.aiff" 2>/dev/null)
[[ -z "$got" ]] || fail "silence produced text: $got"
swiftc -swift-version 5 -target arm64-apple-macosx13.0 tests/main.swift Window.swift TalkKey.swift -o "$T/checks"
"$T/checks" "$T/data/history.json" 2>/dev/null || fail "history or key checks"
echo "PASS"
