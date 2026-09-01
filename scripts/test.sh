#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
BUILD_DIR="$PROJECT_DIR/.build"
TEST_BINARY="$BUILD_DIR/lm-speed-monitor-tests"

mkdir -p "$BUILD_DIR"

xcrun swiftc \
    -swift-version 5 \
    "$PROJECT_DIR/Sources/Models.swift" \
    "$PROJECT_DIR/Sources/LMStatsParser.swift" \
    "$PROJECT_DIR/Sources/LMSCLIResolver.swift" \
    "$PROJECT_DIR/Sources/ComparisonReportBuilder.swift" \
    "$PROJECT_DIR/Sources/PreferencesMigration.swift" \
    "$PROJECT_DIR/Sources/ReconnectBackoff.swift" \
    "$PROJECT_DIR/Tests/main.swift" \
    -o "$TEST_BINARY"

"$TEST_BINARY"
