#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
derived="${DERIVED_DATA:-$PWD/build/DerivedData}"
device="${SIMULATOR_ID:-$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime in reversed(list(devices)):
    if ".iOS-" not in runtime or int(runtime.split("iOS-")[1].split("-")[0]) < 26:
        continue
    for device in devices[runtime]:
        if device["name"].startswith("iPhone"):
            print(device["udid"])
            sys.exit(0)
sys.exit("Install an iOS 26+ simulator for AidokuTests")
')}"
swiftlint lint
xcrun simctl bootstatus "$device" -b
destination="platform=iOS Simulator,id=$device"
xcodebuild -scheme Aidoku -destination "$destination" -derivedDataPath "$derived" \
    -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO build-for-testing
run=$(find "$derived/Build/Products" -maxdepth 1 -name 'Aidoku_iphonesimulator*.xctestrun' -print0 | \
    xargs -0 ls -t | head -n 1)
test -f "$run"
xcodebuild test-without-building -xctestrun "$run" -destination "$destination" -parallel-testing-enabled NO
