#!/bin/bash
set -euo pipefail
work=$1
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys
r=[v for v in json.load(sys.stdin)["runtimes"] if v["isAvailable"] and ".iOS-" in v["identifier"]]
print(max(r,key=lambda v:tuple(map(int,v["version"].split("."))))["identifier"])')
device=$(xcrun simctl create "Eidola sign-in $GITHUB_RUN_ID" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
stage=''
cleanup() {
  xcrun simctl delete "$device" || true
  if [[ -n "$stage" ]]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
xcrun simctl bootstatus "$device" -b
destination="platform=iOS Simulator,id=$device"
xcrun simctl location "$device" set 51.4319,-0.1031
xcrun simctl addmedia "$device" ../client/e2e/fixtures/test-image.jpg
xcrun simctl privacy "$device" grant location io.eidola.app
xcodebuild -project Eidola.xcodeproj -scheme Eidola -configuration Release -jobs 2 \
  -destination "$destination" -derivedDataPath "$work/DerivedData" \
  -packageCachePath "$RUNNER_TOOL_CACHE/eidola-packages" -clonedSourcePackagesDirPath "$work/packages" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- ARCHS=arm64 build-for-testing
stage=$(mktemp -d /private/tmp/eidola-testexec.XXXXXXXX)
ditto "$work/DerivedData/Build/Products" "$stage/Products"
manifests=("$stage"/Products/*.xctestrun)
test "${#manifests[@]}" -eq 1
status=0
xcodebuild test-without-building -xctestrun "${manifests[0]}" -destination "$destination" \
  -parallel-testing-enabled NO -resultBundlePath "$work/Welcome.xcresult" || status=$?
xcrun xcresulttool export attachments --path "$work/Welcome.xcresult" --output-path "$RUNNER_TEMP/eidola-welcome-$GITHUB_RUN_ID"
exit "$status"
