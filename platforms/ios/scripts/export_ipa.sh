#!/usr/bin/env bash
# Archive and export a signed IPA on a Mac with your Apple Developer credentials.
# Usage:
#   TEAM_ID=ABCDE12345 EXPORT_METHOD=development bash scripts/export_ipa.sh
# EXPORT_METHOD: development (self-device debug) | ad-hoc | app-store-connect (or app-store)
set -euo pipefail

ios_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
: "${TEAM_ID:?Set TEAM_ID to your Apple Developer Team ID}"
export_method=${EXPORT_METHOD:-development}

# Xcode 15+ exportOptionsPlist method names: development, ad-hoc, app-store-connect.
[[ "$export_method" == "app-store" ]] && export_method="app-store-connect"

python3 "$ios_dir/scripts/generate_project.py" \
    --bundle-prefix "${BUNDLE_PREFIX:-im.wanxiang.ime.ios}" \
    --app-group "${APP_GROUP:-group.im.wanxiang.ime.ios}" \
    --team-id "$TEAM_ID" \
    $( [[ "${OPEN_ACCESS:-0}" == "1" ]] && echo --open-access || true )

cd "$ios_dir"
xcodegen generate --spec "$ios_dir/WanxiangIOS.xcodegen.json"

archive_path="$ios_dir/build/Wanxiang.xcarchive"
export_dir="$ios_dir/dist/$export_method"
rm -rf "$archive_path" "$export_dir"
mkdir -p "$export_dir"

xcodebuild -project "$ios_dir/WanxiangIOS.xcodeproj" \
    -scheme WanxiangIOS -configuration Release \
    -archivePath "$archive_path" \
    -destination 'generic/platform=iOS' \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    archive

cat > "$export_dir/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>$export_method</string>
	<key>teamID</key>
	<string>$TEAM_ID</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
EOF

xcodebuild -exportArchive \
    -archivePath "$archive_path" \
    -exportPath "$export_dir" \
    -exportOptionsPlist "$export_dir/ExportOptions.plist" \
    -allowProvisioningUpdates

echo "Exported IPA to $export_dir"
