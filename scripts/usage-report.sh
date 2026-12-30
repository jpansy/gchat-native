#!/bin/bash
# Prints what the installed app has counted since a day, if its counts are on.
#
# Usage: scripts/usage-report.sh 2026-12-31

set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 6 -o build/usage-report GChatNative/Usage/UsageCounts.swift scripts/usage-report/main.swift
exec build/usage-report "$@"
