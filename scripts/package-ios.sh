#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
revision=$(git rev-parse --short=8 HEAD)
derived="${DERIVED_DATA:-$PWD/build/DerivedData}"
archive="$PWD/build/Liseron-$revision.xcarchive"
output="$PWD/build/Liseron-$revision.ipa"
mkdir -p build
xcodebuild -scheme Aidoku -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived" -archivePath "$archive" -skipPackagePluginValidation \
    CODE_SIGN_IDENTITY= CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO archive
staging=$(mktemp -d "$PWD/build/package.XXXXXXXX")
mkdir "$staging/Payload"
ditto "$archive/Products/Applications/Aidoku.app" "$staging/Payload/Aidoku.app"
# without the options, macOS attributes become "._" files inside the app
ditto -c -k --norsrc --noextattr --keepParent "$staging/Payload" "$output"
unzip -tq "$output"
shasum -a 256 "$output"
