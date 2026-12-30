#!/bin/bash
# Runs the core tests: history, search, boards, queue, pasteboard, sync, shared boards, the MCP server and fixed bugs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
swift test --package-path "$ROOT/Core"
