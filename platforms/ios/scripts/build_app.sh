#!/usr/bin/env bash
# Build iOS EVO static XCFramework + Wanxiang host app & keyboard extension.
# Env:
#   RUN_TESTS=1        run simulator XCTest (default 0)
#   BUILD_DEVICE=1     build unsigned iphoneos Release app (default 1)
#   SIM_DEVICE="iPhone 16" (default auto-pick available iPhone simulator)
#   BUNDLE_PREFIX / APP_GROUP / TEAM_ID / OPEN_ACCESS=1
set -euo pipefail

ios_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
repo_root=$(cd -- "$ios_dir/../.." && pwd)
shared_scripts="$repo_root/platforms/apple/scripts"

for tool in cmake ninja python3 xcodegen xcodebuild xcrun sips; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing tool: $tool" >&2; exit 1; }
done

if [[ "${SKIP_SDK:-0}" != "1" ]]; then
    work="${WORK_DIR:-$ios_dir/build/sdk-work}"
    python3 "$shared_scripts/build_evo_sdk.py" --kind ios-device \
        --output "$ios_dir/build/sdk-device" --work-dir "$work" --force
    python3 "$shared_scripts/build_evo_sdk.py" --kind ios-sim \
        --output "$ios_dir/build/sdk-sim" --work-dir "$work" --force
    python3 "$shared_scripts/build_evo_sdk.py" \
        --make-xcframework "$ios_dir/build/sdk-device" "$ios_dir/build/sdk-sim" \
        --xcframework-output "$ios_dir/build/sdk/WanxiangRime.xcframework"
    mkdir -p "$ios_dir/build/sdk-include"
    cp "$ios_dir/build/sdk-device/include/rime_api.h" "$ios_dir/build/sdk-include/rime_api.h"
    python3 "$shared_scripts/stage_scheme.py" --output "$ios_dir/build/stage" \
        --cache-dir "$work/cache"
fi

test -f "$ios_dir/build/sdk/WanxiangRime.xcframework/Info.plist"
test -f "$ios_dir/build/stage/rime-data/default.yaml"

# Single-size AppIcon asset catalog (Xcode 14+ generates all sizes, no alpha channel).
iconset="$ios_dir/build/Assets.xcassets/AppIcon.appiconset"
rm -rf "$ios_dir/build/Assets.xcassets"
mkdir -p "$iconset"
python3 "$shared_scripts/make_icon.py" --output "$iconset/icon-1024.png"
cat > "$ios_dir/build/Assets.xcassets/Contents.json" <<'EOF'
{"info":{"author":"xcode","version":1}}
EOF
cat > "$iconset/Contents.json" <<'EOF'
{"images":[{"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
EOF

gen_args=()
[[ -n "${BUNDLE_PREFIX:-}" ]] && gen_args+=(--bundle-prefix "$BUNDLE_PREFIX")
[[ -n "${APP_GROUP:-}" ]] && gen_args+=(--app-group "$APP_GROUP")
[[ -n "${TEAM_ID:-}" ]] && gen_args+=(--team-id "$TEAM_ID")
[[ "${OPEN_ACCESS:-0}" == "1" ]] && gen_args+=(--open-access)
python3 "$ios_dir/scripts/generate_project.py" "${gen_args[@]}"
xcodegen generate --spec "$ios_dir/WanxiangIOS.xcodegen.json"

project="$ios_dir/WanxiangIOS.xcodeproj"
derived="$ios_dir/build/DerivedData"

if [[ "${RUN_TESTS:-0}" == "1" || "${RUN_TESTS:-0}" == "true" ]]; then
    sim_udid="${SIM_UDID:-}"
    if [[ -z "$sim_udid" ]]; then
        sim_udid=$(xcrun simctl list -j devices available | python3 -c '
import sys, json
data = json.load(sys.stdin)
def ver_key(rt):
    tail = rt.rsplit(".iOS-", 1)[-1]
    return tuple(int(x) if x.isdigit() else 0 for x in tail.split("-"))
runtimes = sorted(data.get("devices", {}).keys(), key=ver_key)
found = []
for rt in runtimes:
    for d in data["devices"][rt]:
        if d.get("name", "").startswith("iPhone") and d.get("isAvailable", True):
            found.append(d["udid"])
if not found: raise SystemExit("No available iPhone simulator found")
print(found[-1])
')
    fi
    echo "Testing on simulator UDID: $sim_udid"
    xcodebuild -project "$project" -scheme WanxiangIOS \
        -configuration Debug -derivedDataPath "$derived" \
        -destination "platform=iOS Simulator,id=$sim_udid" \
        CODE_SIGNING_ALLOWED=NO test
fi

if [[ "${BUILD_DEVICE:-1}" == "1" ]]; then
    xcodebuild -project "$project" -scheme WanxiangIOS \
        -configuration Release -derivedDataPath "$derived" \
        -sdk iphoneos -destination 'generic/platform=iOS' \
        CODE_SIGNING_ALLOWED=NO build
    app="$derived/Build/Products/Release-iphoneos/Wanxiang.app"
    test -d "$app"
    test -d "$app/PlugIns/WanxiangKeyboard.appex"
    echo "Built device app: $app"

    mkdir -p "$ios_dir/dist"
    # Package unsigned .app bundle zip for inspection / CI artifact.
    rm -rf "$ios_dir/dist/Payload"
    mkdir -p "$ios_dir/dist/Payload"
    ditto "$app" "$ios_dir/dist/Payload/Wanxiang.app"
    (cd "$ios_dir/dist" && zip -qry "Wanxiang-ios-unsigned.zip" Payload)
    rm -rf "$ios_dir/dist/Payload"
fi
