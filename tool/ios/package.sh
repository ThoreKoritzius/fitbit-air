#!/bin/bash
# Run from the generated Flutter host after flutter build ios --release --no-codesign.
set -euo pipefail
app=build/ios/iphoneos/Runner.app
test -f "$app/Frameworks/App.framework/App"
test -f "$app/Frameworks/fitbit_air.framework/fitbit_air"
test ! -e "$app/embedded.mobileprovision"
xcrun lipo -verify_arch arm64 "$app/Runner"
grep -aq TapFitbitAirIntent "$app/Metadata.appintents/extract.actionsdata"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto --noextattr --norsrc "$app" "$stage/Payload/Runner.app"
name=air-relay-iphone-unsigned.ipa
(cd "$stage" && zip -q -r -y "$name" Payload)
mkdir -p build/unsigned
mv "$stage/$name" build/unsigned/
cd build/unsigned
unzip -tq "$name"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
