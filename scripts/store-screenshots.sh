#!/bin/zsh
# App Store screenshots from the Simulator, signed in as App Review's demo account.
# Usage: scripts/store-screenshots.sh <shot-data-dir> <out-dir> [simulator-id]
#   shot-data-dir: speak_*.json replies saved from the server + decode_input_*.txt
# Default simulator: iPhone 18 Pro Max (6.9", 1320x2868).
set -e
DATA=$1; OUT=$2; SIM=${3:-4DEBFB04-EDFD-4678-94E4-9D764BB9F6DF}
cd "$(dirname $0)/.."
# Builds go on the external drive when it is plugged in (Ada's internal disk is small).
EXT=/Volumes/Ada-2TB-ext/taos-dictate-build
DD=${DERIVED_DATA:-$([ -d /Volumes/Ada-2TB-ext ] && echo $EXT/ddsim || echo build/ddsim)}
xcrun simctl boot $SIM 2>/dev/null || true
xcrun simctl status_bar $SIM override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl privacy $SIM grant microphone com.taoslite.dictate 2>/dev/null || true
R=$OUT/run.xcresult; rm -rf $R $OUT/raw; mkdir -p $OUT
TEST_RUNNER_TAOS_REVIEW_PASSWORD="$(security find-generic-password -s taos-appreview -w)" TEST_RUNNER_SHOT_DIR="$DATA" \
  xcodebuild test -project TaosDictate.xcodeproj -scheme TaosUITests -destination "id=$SIM" \
  -derivedDataPath "$DD" -only-testing:TaosUITests/StoreScreenshotTests${ONLY:+/$ONLY} -resultBundlePath $R \
  | grep -E 'Test Case|error:|XCTAssert|TEST (SUCCEEDED|FAILED)' || true
xcrun xcresulttool export attachments --path $R --output-path $OUT/raw >/dev/null
python3 - "$OUT" <<'PY'
import json, os, re, shutil, sys
out = sys.argv[1]
for t in json.load(open(f"{out}/raw/manifest.json")):
    for a in t["attachments"]:
        name = re.sub(r"_\d+_[0-9A-F-]+\.png$", ".png", a["suggestedHumanReadableName"])
        shutil.copy(f"{out}/raw/{a['exportedFileName']}", f"{out}/{name}")
        print(name)
PY
