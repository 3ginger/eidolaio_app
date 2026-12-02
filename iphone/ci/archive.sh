#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]{0,3}$ ]] || { echo 'Expected a build number from 1 to 9999'; exit 1; }
work=$(mktemp -d "$RUNNER_TEMP/eidola-archive.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work/tmp/" CLANG_MODULE_CACHE_PATH="$work/clang-cache"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$RUNNER_TOOL_CACHE/eidola-packages"
profile=$(python3 ci/signing.py select "$work/export.plist")
xcodebuild -project Eidola.xcodeproj -scheme Eidola -configuration Release -jobs 2 \
  -destination 'generic/platform=iOS' -derivedDataPath "$work/DerivedData" \
  -clonedSourcePackagesDirPath "$work/packages" -packageCachePath "$RUNNER_TOOL_CACHE/eidola-packages" \
  -archivePath "$work/Eidola.xcarchive" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  EIDOLA_SIGN_STYLE=Manual EIDOLA_PROFILE="$profile" EIDOLA_IDENTITY='Apple Distribution' archive
xcodebuild -exportArchive -archivePath "$work/Eidola.xcarchive" -exportOptionsPlist "$work/export.plist" -exportPath "$work/export"
python3 ci/signing.py verify "$work/export/Eidola.ipa" "$BUILD_NUMBER" "$work/check"
out="$RUNNER_TEMP/eidola-release-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
mkdir "$out"
cp "$work/export/Eidola.ipa" "$out/"
ditto -c -k --keepParent "$work/Eidola.xcarchive/dSYMs" "$out/dSYMs.zip"
(cd "$out" && shasum -a 256 Eidola.ipa dSYMs.zip > SHA256.txt)
echo "Signed io.eidola.app build $BUILD_NUMBER from $GITHUB_SHA." >> "$GITHUB_STEP_SUMMARY"
