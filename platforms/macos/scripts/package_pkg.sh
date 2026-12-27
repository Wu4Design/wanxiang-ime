#!/usr/bin/env bash
# Package built Wanxiang.app into a macOS installer (.pkg) and distributable .zip.
# Usage: package_pkg.sh [path/to/Wanxiang.app]
set -euo pipefail

macos_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
repo_root=$(cd -- "$macos_dir/../.." && pwd)
version=$(tr -d '\r\n' < "$repo_root/version.txt")
app_path=${1:-"$macos_dir/build/DerivedData/Build/Products/Release/Wanxiang.app"}
[[ -d "$app_path" ]] || { echo "App bundle not found: $app_path" >&2; exit 1; }

dist_dir="$macos_dir/dist"
stage_root="$macos_dir/build/pkg-root"
work_pkg="$macos_dir/build/Wanxiang-component.pkg"
rm -rf "$dist_dir" "$stage_root" "$work_pkg"
mkdir -p "$dist_dir" "$stage_root" "$macos_dir/build/pkg-scripts"
ditto "$app_path" "$stage_root/Wanxiang.app"

chmod 755 "$macos_dir/pkg/scripts/postinstall"
rm -rf "$macos_dir/build/pkg-scripts"
mkdir -p "$macos_dir/build/pkg-scripts"
cp "$macos_dir/pkg/scripts/postinstall" "$macos_dir/build/pkg-scripts/postinstall"
chmod 755 "$macos_dir/build/pkg-scripts/postinstall"

pkgbuild \
    --root "$stage_root" \
    --component-plist "$macos_dir/pkg/component.plist" \
    --identifier "im.wanxiang.ime.macos" \
    --version "$version" \
    --install-location "/Library/Input Methods" \
    --scripts "$macos_dir/build/pkg-scripts" \
    "$work_pkg"

pkg_out="$dist_dir/wanxiang-macos-$version.pkg"
if [[ -n "${INSTALLER_SIGN_IDENTITY:-}" ]]; then
    productsign --sign "$INSTALLER_SIGN_IDENTITY" "$work_pkg" "$pkg_out"
else
    cp "$work_pkg" "$pkg_out"
fi

zip_out="$dist_dir/wanxiang-macos-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app_path" "$zip_out"

if command -v shasum >/dev/null; then
    (cd "$dist_dir" && shasum -a 256 ./*.pkg ./*.zip > SHA256SUMS.txt)
fi
echo "Packaged: $pkg_out"
echo "Packaged: $zip_out"
