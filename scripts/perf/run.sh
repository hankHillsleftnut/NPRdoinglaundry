#!/bin/bash
# One Debug sample run on the runner's existing iPhone 17 Pro named ci.
set -euo pipefail
OUT="${1:?usage: run.sh <out>}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
# Capture host load before any build or simulator work. No environment contents enter the report.
python3 -c 'import datetime,json,os,subprocess,sys; json.dump(dict(date=datetime.datetime.now(datetime.timezone.utc).date().isoformat(),sha=subprocess.check_output(["git","rev-parse","HEAD"],text=True).strip(),device="iPhone 17 Pro",loadAverage=os.getloadavg()[0]),open(sys.argv[1],"w"))' "$OUT/run.json"
SIMS=$(xcrun simctl list devices available -j)
UDID=$(printf '%s' "$SIMS" | jq -r '.devices[][] | select(.name=="ci" and (.deviceTypeIdentifier | endswith("iPhone-17-Pro"))) | .udid' | head -1)
test -n "$UDID" || { echo 'perf: ci must be an iPhone 17 Pro'; exit 2; }
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
trap 'xcrun simctl status_bar "$UDID" clear || true' EXIT
X=(-project Retrospect/Retrospect.xcodeproj -scheme 'Retrospect · Perf' -configuration Debug
   -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$OUT/dd"
   COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)
xcodebuild build-for-testing "${X[@]}"
xcodebuild test-without-building "${X[@]}" -disableAutomaticPackageResolution -parallel-testing-enabled NO \
  -only-testing:RetrospectUITests/PerfNightlyUITests -resultBundlePath "$OUT/result.xcresult"
