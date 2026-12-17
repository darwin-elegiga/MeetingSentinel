#!/bin/zsh
# Builds a Release copy of Meeting Sentinel and installs it in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="Meeting Sentinel.app"
xcodegen generate >/dev/null
xcodebuild -project MeetingSentinel.xcodeproj -scheme MeetingSentinel -configuration Release \
  -derivedDataPath build/DerivedData -destination 'platform=macOS,arch=arm64' build -quiet
osascript -e 'tell application id "dev.meetingsentinel.MeetingSentinel" to quit' 2>/dev/null || true
sleep 2
rm -rf "/Applications/$APP"
ditto "build/DerivedData/Build/Products/Release/$APP" "/Applications/$APP"
open "/Applications/$APP"
echo "Installed /Applications/$APP"
