#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .artifacts
# Same source cases as Swift Testing, runnable using only Command Line Tools.
swiftc -swift-version 6 -D KEYSAIL_STANDALONE Sources/KeySailCore/*.swift Tests/KeySailCoreTests/CorrectionTests.swift -o .artifacts/KeySailCoreChecks
.artifacts/KeySailCoreChecks
