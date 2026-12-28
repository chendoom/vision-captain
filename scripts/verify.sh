#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Chendoom
# Runs Core tests, then builds both apps without signing. The headset app is
# also built for Release, as the archive is, so code that exists only in Debug
# can't be used outside `#if DEBUG` unnoticed.
# Usage: scripts/verify.sh [folder for build output]
set -e
setopt pipefail
cd "${0:A:h}/.."
out=${1:-${TMPDIR:-/tmp}/vision-hdmi-build}
mkdir -p "$out"
print "== Catalogue copy"
cmp catalogue/v2.json Core/Sources/VisionHDMICore/Resources/catalogue.json
print "== Remote Play framework"
RemotePlay/build.zsh | tail -1
print "== Core tests"
# Only the summary is shown, and the whole output is kept. A warning a test
# records, such as the stream test needing another go, comes partway through,
# so it is shown above the summary with its details.
log="$out/core-tests.log"
(cd Core && swift test --scratch-path "$out/core") > "$log" 2>&1 || core_failed=1
awk '/recorded a warning/ { w = 1; print; next } w && /^(↳|[ \t])/ { print; next } { w = 0 }' "$log"
tail -6 "$log"
[[ -z $core_failed ]] || { print "Whole output: $log"; exit 1; }
print "== Mac app"
xcodebuild -quiet -project VisionHDMI.xcodeproj -scheme "Vision HDMI Mac" -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath "$out/mac" CODE_SIGNING_ALLOWED=NO build
print "== Headset app (simulator)"
xcodebuild -quiet -project VisionHDMI.xcodeproj -scheme "Vision HDMI" -configuration Debug \
  -destination 'generic/platform=visionOS Simulator' -derivedDataPath "$out/vision" CODE_SIGNING_ALLOWED=NO build
print "== Headset app (device)"
xcodebuild -quiet -project VisionHDMI.xcodeproj -scheme "Vision HDMI" -configuration Debug \
  -destination 'generic/platform=visionOS' -derivedDataPath "$out/device" CODE_SIGNING_ALLOWED=NO build
print "== Headset app (device, Release)"
xcodebuild -quiet -project VisionHDMI.xcodeproj -scheme "Vision HDMI" -configuration Release \
  -destination 'generic/platform=visionOS' -derivedDataPath "$out/device-release" CODE_SIGNING_ALLOWED=NO build
print "== Mac app (Release)"
xcodebuild -quiet -project VisionHDMI.xcodeproj -scheme "Vision HDMI Mac" -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$out/mac-release" CODE_SIGNING_ALLOWED=NO build
print "All passed"
