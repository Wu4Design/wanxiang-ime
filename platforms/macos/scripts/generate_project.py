#!/usr/bin/env python3
"""Generate XcodeGen JSON spec for WanxiangMac (IMKit app + XCTest bundle)."""
import argparse
import json
from pathlib import Path

MACOS_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = MACOS_DIR.parents[1]

SHARED_ENGINE_DIR = "../../shared/apple/engine"
ENGINE_SOURCES = [
    f"{SHARED_ENGINE_DIR}/WXRimeEngine.mm",
    f"{SHARED_ENGINE_DIR}/WXModelDownloader.mm",
]


def load_version():
    raw = (REPO_ROOT / "version.txt").read_text(encoding="utf-8").strip()
    if len(raw.split(".")) != 3:
        raise ValueError(f"Invalid version.txt: {raw}")
    return raw


def header_search_paths():
    return "$(SRCROOT)/build/sdk/include $(SRCROOT)/../../shared/apple/engine"


def link_flags():
    # -l form with LIBRARY_SEARCH_PATHS survives spaces in SRCROOT paths.
    return "-all_load -lWanxiangRime"


def build_spec(bundle_id="im.wanxiang.ime.macos", deployment_target="13.0"):
    version = load_version()
    info_props = {
        "CFBundleDisplayName": "万象拼音",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
        "CFBundleName": "Wanxiang",
        "CFBundleIconFile": "AppIcon.icns",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "TISInputSourceID": "im.wanxiang.ime.macos",
        "InputMethodConnectionName": "WanxiangIME_Connection",
        "InputMethodServerControllerClass": "WanxiangInputController",
        "LSBackgroundOnly": False,
        "LSUIElement": True,
        "NSPrincipalClass": "NSApplication",
        "TICapsLockLanguageSwitchCapable": True,
        "ComponentInputModeDict": {
            "tsInputModeListKey": {
                "im.wanxiang.ime.macos.Hans": mode_dict("im.wanxiang.ime.macos.Hans", "zh-Hans", True),
                "im.wanxiang.ime.macos.Hant": mode_dict("im.wanxiang.ime.macos.Hant", "zh-Hant", False),
            },
            "tsVisibleInputModeOrderedArrayKey": [
                "im.wanxiang.ime.macos.Hans",
                "im.wanxiang.ime.macos.Hant",
            ],
        },
    }
    # Controller class name must match runtime Objective-C class name (WXInputController).
    info_props["InputMethodServerControllerClass"] = "WXInputController"

    base_settings = {
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_CXX_STANDARD": "c++17",
        "CLANG_CXX_LIBRARY": "libc++",
        "MACOSX_DEPLOYMENT_TARGET": deployment_target,
        "MARKETING_VERSION": version,
        "CURRENT_PROJECT_VERSION": version,
        "HEADER_SEARCH_PATHS": header_search_paths(),
        "LIBRARY_SEARCH_PATHS": "$(SRCROOT)/build/sdk/lib",
        "OTHER_LDFLAGS": link_flags(),
        "GCC_C_LANGUAGE_STANDARD": "gnu17",
    }

    app_target = {
        "type": "application",
        "platform": "macOS",
        "sources": [
            {"path": "Sources"},
            {"path": f"{SHARED_ENGINE_DIR}/WXRimeEngine.mm"},
            {"path": f"{SHARED_ENGINE_DIR}/WXModelDownloader.mm"},
            {"path": "build/stage/rime-data", "type": "folder"},
            {"path": "build/AppIcon.icns", "buildPhase": "resources"},
        ],
        "info": {"path": "build/Info.plist", "properties": info_props},
        "entitlements": {
            "path": "build/WanxiangMac.entitlements",
            "properties": {
                "com.apple.security.app-sandbox": False,
                "com.apple.security.network.client": True,
            },
        },
        "settings": {
            "base": dict(base_settings, **{
                "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
                "PRODUCT_NAME": "Wanxiang",
                "EXECUTABLE_NAME": "Wanxiang",
                "CODE_SIGN_STYLE": "Automatic",
            }),
        },
        "dependencies": [
            {"sdk": "InputMethodKit.framework"},
            {"sdk": "Carbon.framework"},
            {"sdk": "AppKit.framework"},
            {"sdk": "Foundation.framework"},
            {"sdk": "CoreServices.framework"},
        ],
    }

    test_target = {
        "type": "bundle.unit-test",
        "platform": "macOS",
        "sources": [
            {"path": "Tests/WXMacTests.mm"},
            {"path": "Sources/WXRimeKeyMap.mm"},
            *[{"path": p} for p in ENGINE_SOURCES],
            {"path": "build/stage/rime-data", "type": "folder"},
        ],
        "info": {"path": "build/Tests-Info.plist", "properties": {
            "CFBundleName": "WanxiangMacTests",
            "CFBundleExecutable": "$(EXECUTABLE_NAME)",
            "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
            "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
            "CFBundleShortVersionString": "$(MARKETING_VERSION)",
            "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        }},
        "settings": {
            "base": dict(base_settings, **{
                "PRODUCT_BUNDLE_IDENTIFIER": f"{bundle_id}.tests",
                "PRODUCT_NAME": "WanxiangMacTests",
            }),
        },
        "dependencies": [{"sdk": "XCTest.framework"}],
    }

    return {
        "name": "WanxiangMac",
        "options": {
            "deploymentTarget": {"macOS": deployment_target},
            "bundleIdPrefix": "im.wanxiang",
            "createIntermediateGroups": True,
        },
        "settings": {"base": {"CLANG_ENABLE_OBJC_ARC": "YES"}},
        "targets": {"WanxiangMac": app_target, "WanxiangMacTests": test_target},
        "schemes": {
            "WanxiangMac": {
                "build": {"targets": {"WanxiangMac": ["run", "test", "profile", "archive", "analyze"], "WanxiangMacTests": ["test"]}},
                "run": {"config": "Debug"},
                "test": {"config": "Debug", "targets": ["WanxiangMacTests"]},
                "archive": {"config": "Release"},
            }
        },
    }


def mode_dict(source_id, language, is_default):
    return {
        "TISInputSourceID": source_id,
        "TISIntendedLanguage": language,
        "tsInputModeAlternateMenuIconFileKey": "AppIcon.icns",
        "tsInputModeCharacterRepertoireKey": ["Hans", "Hant"],
        "tsInputModeDefaultStateKey": is_default,
        "tsInputModeIsVisibleKey": True,
        "tsInputModeMenuIconFileKey": "AppIcon.icns",
        "tsInputModePaletteIconFileKey": "AppIcon.icns",
        "tsInputModePrimaryInScriptKey": True,
        "tsInputModeScriptKey": "smUnicodeScript",
    }


def write_spec(output_path, bundle_id="im.wanxiang.ime.macos"):
    spec = build_spec(bundle_id)
    out = Path(output_path)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(spec, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=MACOS_DIR / "WanxiangMac.xcodegen.json")
    parser.add_argument("--bundle-id", default="im.wanxiang.ime.macos")
    args = parser.parse_args()
    out = write_spec(args.output, args.bundle_id)
    print(f"Wrote {out}")


if __name__ == "__main__":
    main()
