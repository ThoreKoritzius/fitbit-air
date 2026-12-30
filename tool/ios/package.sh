#!/bin/bash
# Run from the generated Flutter host after flutter build ios --release --no-codesign.
set -euo pipefail
app=build/ios/iphoneos/Runner.app
test -f "$app/Frameworks/App.framework/App"
test -f "$app/Frameworks/fitbit_air.framework/fitbit_air"
test ! -e "$app/embedded.mobileprovision"
xcrun lipo "$app/Runner" -verify_arch arm64
for intent in TapFitbitAirIntent RingFitbitAirIntent StopFitbitAirIntent; do
  grep -aq "$intent" "$app/Metadata.appintents/extract.actionsdata"
done
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto --noextattr --norsrc "$app" "$stage/Payload/Runner.app"
# Some Flutter builds stage App.framework with the binary at mode 0644.
chmod 755 "$stage/Payload/Runner.app/Frameworks/App.framework/App"
name=air-relay-iphone-unsigned.ipa
(cd "$stage" && zip -q -r -y "$name" Payload)
mkdir -p build/unsigned
mv "$stage/$name" build/unsigned/
cd build/unsigned
unzip -tq "$name"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
