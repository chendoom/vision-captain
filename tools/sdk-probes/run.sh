#!/bin/zsh
# SPDX-License-Identifier: AGPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Chendoom
# Type-checks small probes against the newest installed visionOS SDK.
# A probe in should-fail/ that starts compiling means Apple has opened that API: re-read the plan.
cd "${0:A:h}" || exit 1
sdk=$(xcrun --sdk xros --show-sdk-path) || exit 1
ver=$(xcrun --sdk xros --show-sdk-version)
print "visionOS SDK $ver"
changed=0
check() {
  local expected=$1 file=$2
  if xcrun swiftc -typecheck -sdk "$sdk" -target "arm64-apple-xros$ver" "$file" >/dev/null 2>&1; then actual=compiles; else actual=fails; fi
  if [[ $actual == $expected ]]; then mark=ok; else mark=CHANGED; changed=1; fi
  printf '%-8s %-9s %s\n' "$mark" "$actual" "${file:t:r}"
}
for f in should-compile/*.swift; do check compiles "$f"; done
for f in should-fail/*.swift; do check fails "$f"; done
exit $changed
