#!/bin/sh
# Run on macOS with Xcode installed: sh scripts/build.sh
set -eu
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen generate

xcodebuild -project LiveDolmetscherUA.xcodeproj -scheme LiveDolmetscherUA \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
