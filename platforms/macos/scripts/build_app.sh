#!/usr/bin/env bash
# Build Wanxiang macOS app (universal Release by default) and run tests on demand.
# Env:
#   CONFIGURATION=Release|Debug (default Release)
#   RUN_TESTS=1|0 (default 0)
#   SKIP_SDK=0|1  (reuse existing build/sdk and build/stage)
#   BUILD_ARCHS="arm64 x86_64" (app architectures; default universal on Release)
set -euo pipefail

macos_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
repo_root=$(cd -- "$macos_dir/../.." && pwd)
shared_scripts="$repo_root/platforms/apple/scripts"

for tool in cmake ninja python3 xcodegen xcodebuild xcrun; do
    command -v "$tool" >/dev/null 2>&1 || { echo "Missing tool: $tool" >&2; exit 1; }
done

configuration=${CONFIGURATION:-Release}
skip_sdk=${SKIP_SDK:-0}
work_dir=${WORK_DIR:-"$macos_dir/build/sdk-work"}

if [[ "$skip_sdk" != "1" ]]; then
    python3 "$shared_scripts/build_evo_sdk.py" --kind macos \
        --output "$macos_dir/build/sdk" --work-dir "$work_dir" --force
    python3 "$shared_scripts/stage_scheme.py" --output "$macos_dir/build/stage" \
        --cache-dir "$work_dir/sources-cache"
fi

test -f "$macos_dir/build/sdk/lib/libWanxiangRime.a"
test -f "$macos_dir/build/stage/rime-data/default.yaml"

# Build AppIcon.icns with native macOS tools.
master_png="$macos_dir/build/icon-master.png"
iconset="$macos_dir/build/AppIcon.iconset"
rm -rf "$iconset"
mkdir -p "$iconset"
python3 "$shared_scripts/make_icon.py" --output "$master_png"
while read -r name px; do
    sips -z "$px" "$px" "$master_png" --out "$iconset/$name" >/dev/null
done <<'EOF'
icon_16x16.png 16
icon_16x16@2x.png 32
icon_32x32.png 32
icon_32x32@2x.png 64
icon_128x128.png 128
icon_128x128@2x.png 256
icon_256x256.png 256
icon_256x256@2x.png 512
icon_512x512.png 512
icon_512x512@2x.png 1024
EOF
iconutil -c icns "$iconset" -o "$macos_dir/build/AppIcon.icns"

python3 "$macos_dir/scripts/generate_project.py"
xcodegen generate --spec "$macos_dir/WanxiangMac.xcodegen.json"

sign_args=()
if [[ -n "${CODE_SIGN_IDENTITY:-}" ]]; then
    sign_args+=("CODE_SIGN_IDENTITY=$CODE_SIGN_IDENTITY")
    sign_args+=("CODE_SIGN_STYLE=${CODE_SIGN_STYLE:-Manual}")
else
    sign_args+=("CODE_SIGNING_ALLOWED=NO")
fi

derived="$macos_dir/build/DerivedData"
if [[ "${RUN_TESTS:-0}" == "1" || "${RUN_TESTS:-0}" == "true" ]]; then
    xcodebuild -project "$macos_dir/WanxiangMac.xcodeproj" \
        -scheme WanxiangMac -configuration Debug \
        -derivedDataPath "$derived" \
        -destination 'platform=macOS' \
        ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=YES \
        CODE_SIGNING_ALLOWED=NO test
fi

build_archs=${BUILD_ARCHS:-"arm64 x86_64"}
xcodebuild -project "$macos_dir/WanxiangMac.xcodeproj" \
    -scheme WanxiangMac -configuration "$configuration" \
    -derivedDataPath "$derived" \
    ARCHS="$build_archs" ONLY_ACTIVE_ARCH=NO \
    "${sign_args[@]}" build

app="$derived/Build/Products/$configuration/Wanxiang.app"
test -x "$app/Contents/MacOS/Wanxiang"
echo "Built $app"
