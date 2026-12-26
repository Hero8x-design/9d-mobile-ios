#!/bin/bash
# 9D Remote "Play away from home": builds ninelink/build/Ninelink.xcframework with gomobile bind
# (iOS device arm64 + simulator arm64/x86_64, static framework, linked by the iOS target
# "Moonlight"; see Moonlight.xcodeproj). Used by .github/workflows/9d-ios.yml on a macOS
# runner (needs Xcode, Go from go.mod and network for the Go module download).
# The output is NOT in git (.gitignore).
#
# Usage: ninelink/build-xcframework.sh [ios-min-version]
#   ios-min-version: default = the iOS target's IPHONEOS_DEPLOYMENT_TARGET (from
#   xcodebuild -showBuildSettings), at least 13.0.
# Every failure prints its cause as a GitHub ::error annotation.

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOD="$ROOT/ninelink"
OUT="$MOD/build/Ninelink.xcframework"
LOG_DIR="${LOG_DIR:-${RUNNER_TEMP:-/tmp}/logs}"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/ninelink-gomobile.log"
: > "$LOG"

# fail <title> <message>: annotation with the message and the end of the log
fail() {
  local tail
  tail=$(grep -vE '^\s*$' "$LOG" 2>/dev/null | tail -n 40 | sed -E 's#^/Users/runner/work/[^/]+/[^/]+/##' | sed ':a;N;$!ba;s/%/%25/g;s/\r//g;s/\n/%0A/g')
  echo "::error title=Ninelink: $1::$2${tail:+%0A$tail}"
  exit 1
}

run() {
  echo "+ $*" | tee -a "$LOG"
  "$@" 2>&1 | tee -a "$LOG"
  return "${PIPESTATUS[0]}"
}

command -v go > /dev/null || fail "Go missing" "go is not on PATH (actions/setup-go step)"
run go version || fail "Go" "go version failed"

# gomobile / gobind at the exact golang.org/x/mobile version of ninelink/go.mod
MOBILE_VER=$(cd "$MOD" && go list -m -f '{{.Version}}' golang.org/x/mobile 2>>"$LOG")
[ -n "$MOBILE_VER" ] || fail "go.mod" "cannot read the golang.org/x/mobile version from ninelink/go.mod"
run go install "golang.org/x/mobile/cmd/gomobile@$MOBILE_VER" || fail "gomobile install" "go install gomobile@$MOBILE_VER failed"
run go install "golang.org/x/mobile/cmd/gobind@$MOBILE_VER" || fail "gobind install" "go install gobind@$MOBILE_VER failed"
export PATH="$(go env GOPATH)/bin:$PATH"
run gomobile init || fail "gomobile init" "gomobile init failed"

# Same minimum iOS version as the app target
MIN_IOS="${1:-}"
if [ -z "$MIN_IOS" ]; then
  MIN_IOS=$(cd "$ROOT" && xcodebuild -showBuildSettings -project Moonlight.xcodeproj -target Moonlight \
    -configuration Release -sdk iphoneos 2>>"$LOG" | awk -F' = ' '/^ *IPHONEOS_DEPLOYMENT_TARGET = /{print $2; exit}')
fi
if ! [[ "$MIN_IOS" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  echo "::warning title=Ninelink::cannot read IPHONEOS_DEPLOYMENT_TARGET ('$MIN_IOS'), using 13.0"
  MIN_IOS=13.0
fi
if [ "$(printf '%s\n%s\n' "$MIN_IOS" 13.0 | sort -V | head -n 1)" != "13.0" ]; then
  MIN_IOS=13.0
fi
echo "Ninelink: minimum iOS $MIN_IOS, gomobile $MOBILE_VER" | tee -a "$LOG"

# Tailscale's own version numbers, as its build_dist.sh sets them: without them a gomobile
# build calls itself "<version>-ERR-BuildInfo" (in the app and to Tailscale)
TS_VER=$(cd "$MOD" && go list -m -f '{{.Version}}' tailscale.com 2>>"$LOG" | sed 's/^v//')
[[ "$TS_VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "go.mod" "cannot read the tailscale.com version from ninelink/go.mod ('$TS_VER')"
STAMP="-X tailscale.com/version.longStamp=$TS_VER -X tailscale.com/version.shortStamp=$TS_VER"

rm -rf "$OUT"
mkdir -p "$(dirname "$OUT")"
# ts_omit_logtail: Tailscale log upload compiled out (BuildInfo().logtailCompiledIn = false)
(cd "$MOD" && run gomobile bind -v -target=ios,iossimulator -iosversion "$MIN_IOS" \
  -tags ts_omit_logtail -trimpath -ldflags="-s -w $STAMP" -o "$OUT" .) \
  || fail "gomobile bind" "gomobile bind -target=ios,iossimulator failed"

[ -f "$OUT/Info.plist" ] || fail "gomobile bind" "no $OUT/Info.plist after gomobile bind"
HDR=$(find "$OUT" -path '*Headers/Ninelink.objc.h' | head -n 1)
[ -n "$HDR" ] || fail "gomobile bind" "Ninelink.objc.h missing from the xcframework"
for SYM in NinelinkStart NinelinkStartProxy NinelinkProxyAlive NinelinkRestartProxies NinelinkSetDefaultInterface NinelinkForceRebind; do
  grep -q "$SYM" "$HDR" || fail "gomobile bind" "$SYM missing from Ninelink.objc.h"
done

SLICES=""
for BIN in "$OUT"/*/Ninelink.framework/Ninelink; do
  [ -f "$BIN" ] || continue
  SLICE=$(basename "$(dirname "$(dirname "$BIN")")")
  SLICES="$SLICES $SLICE=$(du -h "$BIN" | cut -f1)($(lipo -archs "$BIN" 2>/dev/null | tr ' ' '+'))"
done
echo "::notice title=Ninelink.xcframework::$(du -sh "$OUT" | cut -f1) total; static archives:$SLICES; min iOS $MIN_IOS; Tailscale $TS_VER; tags ts_omit_logtail"
exit 0
