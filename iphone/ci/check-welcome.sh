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
attachments="$RUNNER_TEMP/eidola-welcome-$GITHUB_RUN_ID"
xcrun xcresulttool export attachments --path "$work/Welcome.xcresult" --output-path "$attachments"
python3 - "$attachments" "$RUNNER_TEMP/eidola-screens-$GITHUB_RUN_ID" <<'PYTHON'
import json
import pathlib
import re
import subprocess
import sys

source, output = map(pathlib.Path, sys.argv[1:])
output.mkdir(exist_ok=True)
for test in json.loads((source / "manifest.json").read_text()):
    for item in test.get("attachments", []):
        name = item["suggestedHumanReadableName"].split("_0_", 1)[0]
        if not item["exportedFileName"].endswith(".png") or not re.fullmatch(r"[A-Za-z][A-Za-z -]+", name):
            continue
        subprocess.run(["sips", "-Z", "960", "-s", "format", "jpeg", str(source / item["exportedFileName"]),
                        "--out", str(output / (name + ".jpg"))], check=True, stdout=subprocess.DEVNULL)
PYTHON
exit "$status"
