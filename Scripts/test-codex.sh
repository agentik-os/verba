#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
VERBA_TEST_DIR=$(mktemp -d)
trap 'rm -rf "$VERBA_TEST_DIR"' EXIT
swiftc -parse-as-library Sources/Verba/CodexClient.swift Scripts/CodexClientTests.swift -o "$VERBA_TEST_DIR/codex-tests"
"$VERBA_TEST_DIR/codex-tests" "$PWD/Scripts/fixtures/fake-codex.py"
