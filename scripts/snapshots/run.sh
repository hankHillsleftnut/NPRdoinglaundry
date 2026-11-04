#!/bin/bash
# scripts/snapshots/run.sh <base> <head> <out> [--smoke]
# P.snapshots.a, on a Mac with Xcode: matrix → build-for-testing the `Retrospect · Snapshots` scheme →
# shoot every case on ONE simulator (iPhone 17 Pro; status bar pinned to 9:41, full bars) → <out>/after/.
# Then `compare.mjs <out>/before <out>/after` writes <out>/report.md (slot enforcement except on --smoke).
#   SNAPSHOT_SIM        simulator name (default: `ci` on CI, else preview-17pro / iPhone 17 Pro)
#   DERIVED_DATA        xcodebuild derived data path (default: <out>/dd)
# The matrix and out paths reach the UI test as `TEST_RUNNER_SNAPSHOT_MATRIX` / `TEST_RUNNER_SNAPSHOT_OUT` on
# test-without-building: the Snapshots scheme has no test plan, so xcodebuild forwards them (a `$(VAR)` in the
# scheme's environment is written literally into the .xctestrun and never expanded; TEST_RUNNER_* do not cross a
# test plan, which is why the Platform plan cannot be used). build-for-testing is incremental, so it always runs.
# Locally, run it through pipeline/xcb.sh (the machine-wide build lock); CI's single Mac runner serialises jobs itself.
set -euo pipefail
BASE="${1:?base sha}"; HEAD="${2:?head sha}"; OUT="${3:?out dir}"; shift 3
SMOKE=""; [ "${1:-}" = "--smoke" ] && SMOKE="--smoke"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
DD="${DERIVED_DATA:-$OUT/dd}"
mkdir -p "$OUT/after"

node "$HERE/matrix.mjs" "$BASE" "$HEAD" $SMOKE --out "$OUT/matrix.json"
CASES=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).cases.length)' "$OUT/matrix.json")
if [ "$CASES" = 0 ]; then
  echo "snapshots: no cases to shoot (no app change)"; echo '{}' > "$OUT/after/frames.json"
  # compare still runs for the report; with --matrix it lists as "removed" only cases the matrix selected (none here)
  node "$HERE/compare.mjs" "$OUT/before" "$OUT/after" --out "$OUT" --matrix "$OUT/matrix.json"
  exit 0
fi

SIMS=$(xcrun simctl list devices available -j)
pick() { local n; for n in "$@"; do u=$(printf '%s' "$SIMS" | jq -r --arg n "$n" '.devices[][] | select(.name==$n) | .udid' | head -1); [ -n "$u" ] && { echo "$u"; return; }; done; }
if [ -n "${SNAPSHOT_SIM:-}" ]; then UDID=$(pick "$SNAPSHOT_SIM")
elif [ -n "${GITHUB_ACTIONS:-}" ]; then UDID=$(pick ci)
else UDID=$(pick preview-17pro "iPhone 17 Pro"); fi
[ -n "${UDID:-}" ] || { echo "snapshots: no simulator (SNAPSHOT_SIM, ci, preview-17pro or iPhone 17 Pro)"; exit 1; }
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1 || true
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
trap 'xcrun simctl status_bar "$UDID" clear || true' EXIT

cd "$ROOT"
export TEST_RUNNER_SNAPSHOT_MATRIX="$OUT/matrix.json" TEST_RUNNER_SNAPSHOT_OUT="$OUT/after"
X=(-project Retrospect/Retrospect.xcodeproj -scheme "Retrospect · Snapshots" -destination "platform=iOS Simulator,id=$UDID"
   -configuration Debug -derivedDataPath "$DD" COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)
xcodebuild -resolvePackageDependencies -project Retrospect/Retrospect.xcodeproj -scheme Retrospect -derivedDataPath "$DD" -quiet
xcodebuild build-for-testing "${X[@]}" -disableAutomaticPackageResolution -quiet
# xcodebuild's own status is taken first (a `| grep || true` pipeline would report `true`'s 0 when nothing matched)
set +e
xcodebuild test-without-building "${X[@]}" -disableAutomaticPackageResolution \
  -only-testing:RetrospectUITests/SnapshotMatrixUITests > "$OUT/xcodebuild-test.log" 2>&1
RC=$?
set -e
grep -E "Test Case|error:|failed|TEST EXECUTE" "$OUT/xcodebuild-test.log" || true
[ -f "$OUT/after/frames.json" ] || echo '{}' > "$OUT/after/frames.json"
ENFORCE=()
[ -n "$SMOKE" ] || ENFORCE=(--enforce)
COMPARE_RC=0
node "$HERE/compare.mjs" "$OUT/before" "$OUT/after" --out "$OUT" --matrix "$OUT/matrix.json" --frames "$OUT/after/frames.json" ${ENFORCE[@]+"${ENFORCE[@]}"} || COMPARE_RC=$?
[ $RC -eq 0 ] || echo "snapshots: the capture run reported failures (rc=$RC); the stills that were taken are in $OUT/after"
[ $COMPARE_RC -eq 0 ] || echo "snapshots: the comparison reported failures (rc=$COMPARE_RC); see $OUT/report.md"
[ $RC -eq 0 ] || exit $RC
exit $COMPARE_RC
