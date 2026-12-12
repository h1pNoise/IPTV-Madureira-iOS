#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build
python3 - <<'PY'
from pathlib import Path
Path('build/OnDemandCore.swift').write_text(Path('IPTVMadureira/OnDemand.swift').read_text().split('struct OnDemandScreen:')[0])
PY
xcrun swiftc -swift-version 5 -parse-as-library IPTVMadureira/Catalog.swift build/OnDemandCore.swift IPTVMadureira/SubtitleCore.swift IPTVMadureira/OSRedirectRules.swift scripts/CoreChecks.swift -o build/catalog-checks
build/catalog-checks
pod install --repo-update

xcodebuild -workspace IPTVMadureira.xcworkspace -scheme IPTVMadureira \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

app='build/Build/Products/Release-iphoneos/IPTVMadureira.app'
test -f "$app/IPTVMadureira"
/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist"
file "$app/IPTVMadureira" | grep -q arm64
mkdir -p build/package/Payload
ditto "$app" build/package/Payload/IPTVMadureira.app
mkdir -p output
ditto -c -k --keepParent build/package/Payload output/IPTV-Madureira-iOS.ipa
unzip -t output/IPTV-Madureira-iOS.ipa
shasum -a 256 output/IPTV-Madureira-iOS.ipa
