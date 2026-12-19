#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/cache build/qa
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15" -module-cache-path "$PWD/build/cache" \
    Sources/MarkdownReply.swift Tests/MarkdownTests.swift -o build/qa/MarkdownTests
build/qa/MarkdownTests
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15" -module-cache-path "$PWD/build/cache" \
    Sources/{Chat,Inference,LocalServer}.swift Tests/LocalSmoke.swift -o build/qa/LocalSmoke
build/qa/LocalSmoke
