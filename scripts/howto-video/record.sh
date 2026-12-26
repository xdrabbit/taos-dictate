#!/bin/zsh
# Records one scene of the tutorial videos in the Simulator.
# Usage: scripts/howto-video/record.sh <en|es> <Scene> [simulator-id]    (Scene = HowtoVideoTests.test<Scene>)
# Writes ~/dev/taos-howto/raw/<lang>-<Scene>.mp4 and .marks (unix times; "video" is the first frame).
# Speech comes from ~/dev/taos-howto/audio (say.py there). Build the tests first.
cd "$(dirname $0)/../.."
L=$1; SCENE=$2
[ $L = es ] && SIM=${3:-$(xcrun simctl list devices | sed -n 's/.*TAOS howto es (\([0-9A-F-]*\)).*/\1/p')} || SIM=${3:-4DEBFB04-EDFD-4678-94E4-9D764BB9F6DF}
OUT=${HOWTO_DIR:-$HOME/dev/taos-howto}; DD=/Volumes/Ada-2TB-ext/taos-dictate-build/ddsim
F=$OUT/raw/$L-$SCENE; rm -f $F.mp4 $F.marks $F.log
xcrun simctl boot $SIM 2>/dev/null
xcrun simctl ui $SIM appearance light
xcrun simctl status_bar $SIM override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState charged --batteryLevel 100
xcrun simctl privacy $SIM grant microphone com.taoslite.dictate 2>/dev/null
G=$(xcrun simctl get_app_container $SIM com.taoslite.dictate groups 2>/dev/null | cut -f2)
xcrun simctl io $SIM recordVideo --codec h264 --force $F.mp4 2> $F.rec &
REC=$!
until grep -q "Recording started" $F.rec 2>/dev/null || ! kill -0 $REC 2>/dev/null; do sleep 0.02; done
echo "video $(python3 -c 'import time;print(time.time())')" > $F.marks
TEST_RUNNER_TAOS_REVIEW_PASSWORD="$(security find-generic-password -s taos-appreview -w)" \
TEST_RUNNER_HOWTO_DIR=$OUT TEST_RUNNER_HOWTO_GROUP=$G TEST_RUNNER_HOWTO_LANG=$L TEST_RUNNER_HOWTO_SCENE=$SCENE \
  xcodebuild test-without-building -project TaosDictate.xcodeproj -scheme TaosUITests -destination "id=$SIM" \
  -derivedDataPath $DD -only-testing:TaosUITests/HowtoVideoTests/test$SCENE > $F.log 2>&1
kill -INT $REC; wait $REC 2>/dev/null; rm -f $F.rec
grep -hE "Test Case.*(passed|failed)|error:" $F.log | sed "s/^/$L $SCENE: /"
rm -f $G/demo.pcm $G/demo.started
