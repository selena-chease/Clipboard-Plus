#!/bin/bash
# Runs the core tests: history, search, boards, queue, pasteboard, sync, shared boards and the MCP server.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
swift test --package-path "$ROOT/Core"
