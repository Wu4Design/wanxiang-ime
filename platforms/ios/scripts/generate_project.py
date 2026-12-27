#!/usr/bin/env python3
"""Generate XcodeGen JSON spec for iOS host app, keyboard extension and unit tests."""
import argparse
import json
from pathlib import Path

IOS_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = IOS_DIR.parents[1]

ENGINE_DIR = "../../shared/apple/engine"
ENGINE_MM = [
    f"{ENGINE_DIR}/WXRimeEngine.mm",
    f"{ENGINE_DIR}/WXModelDownloader.mm",
]
WORKSPACE_MM = "Shared/WXWorkspace.mm"
XC_FRAMEWORK = "build/sdk/WanxiangRime.xcframework"


def load_version():
    return (REPO_ROOT / "version.txt").read_text(encoding="utf-8").strip()


def build_spec(bundle_prefix="im.wanxiang.ime.ios",
               app_group="group.im.wanxiang.ime.ios",
               team_id="",
               open_access=False,
               deployment_target="15.0"):
    version = load_version()

    common_settings = {
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_CXX_STANDARD": "c++17",
        "CLANG_CXX_LIBRARY": "libc++",
        "IPHONEOS_DEPLOYMENT_TARGET": deployment_target,
        "MARKETING_VERSION": version,
        "CURRENT_PROJECT_VERSION": version,
        "TARGETED_DEVICE_FAMILY": "1,2",
        "HEADER_SEARCH_PATHS": (
            f"$(SRCROOT)/build/sdk-include $(SRCROOT)/{ENGINE_DIR} $(SRCROOT)/Shared"
        ),
        # -all_load applies to the only static archive (WanxiangRime.xcframework slice).
        "OTHER_LDFLAGS": "-all_load",
        "CODE_SIGN_STYLE": "Automatic",
    }
    if team_id:
        common_settings["DEVELOPMENT_TEAM"] = team_id

    ext_dep = {"framework": XC_FRAMEWORK, "embed": False, "link": True}

    host_info = {
        "CFBundleDisplayName": "万象拼音",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "CFBundleName": "Wanxiang",
        "UILaunchScreen": {},
        "UIApplicationSceneManifest": {
            "UIApplicationSupportsMultipleScenes": False,
            "UISceneConfigurations": {
                "UIWindowSceneSessionRoleApplication": [
                    {
                        "UISceneConfigurationName": "Default Configuration",
                        "UISceneDelegateClassName": "WXSceneDelegate",
                    }
                ]
            },
        },
        "UIApplicationSupportsIndirectInputEvents": True,
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
        "CFBundleURLTypes": [
            {"CFBundleURLName": "im.wanxiang.ime.ios", "CFBundleURLSchemes": ["wanxiangime"]}
        ],
        "UIFileSharingEnabled": True,
        "LSSupportsOpeningDocumentsInPlace": True,
        "WXAppGroupIdentifier": "$(WANXIANG_APP_GROUP)",
    }

    keyboard_info = {
        "CFBundleDisplayName": "万象拼音键盘",
        "CFBundleExecutable": "$(EXECUTABLE_NAME)",
        "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
        "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
        "CFBundleShortVersionString": "$(MARKETING_VERSION)",
        "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        "CFBundleName": "WanxiangKeyboard",
        "WXAppGroupIdentifier": "$(WANXIANG_APP_GROUP)",
        "NSExtension": {
            "NSExtensionPointIdentifier": "com.apple.keyboard-service",
            "NSExtensionPrincipalClass": "WXKeyboardViewController",
            "NSExtensionAttributes": {
                "IsASCIICapable": False,
                "PrefersRightToLeft": False,
                "PrimaryLanguage": "zh-Hans",
                "RequestsOpenAccess": bool(open_access),
            },
        },
    }

    host = {
        "type": "application",
        "platform": "iOS",
        "sources": [
            {"path": "HostApp"},
            *[{"path": p} for p in ENGINE_MM],
            {"path": WORKSPACE_MM},
            {"path": "Shared/PrivacyInfo.xcprivacy", "buildPhase": "resources"},
            {"path": "build/stage/rime-data", "type": "folder"},
            {"path": "build/stage/rime-scheme-manifest.json", "buildPhase": "resources"},
            {"path": "build/Assets.xcassets"},
        ],
        "info": {"path": "build/Host-Info.plist", "properties": host_info},
        "entitlements": {
            "path": "build/Host.entitlements",
            "properties": {"com.apple.security.application-groups": ["$(WANXIANG_APP_GROUP)"]},
        },
        "settings": {
            "base": dict(common_settings, **{
                "PRODUCT_BUNDLE_IDENTIFIER": bundle_prefix,
                "PRODUCT_NAME": "Wanxiang",
                "WANXIANG_APP_GROUP": app_group,
                "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
            }),
        },
        "dependencies": [
            {"target": "WanxiangKeyboard"},
            {"sdk": "UIKit.framework"},
            {"sdk": "Foundation.framework"},
            {"sdk": "UniformTypeIdentifiers.framework"},
            ext_dep,
        ],
    }

    keyboard = {
        "type": "app-extension",
        "platform": "iOS",
        "sources": [
            {"path": "Keyboard"},
            *[{"path": p} for p in ENGINE_MM],
            {"path": WORKSPACE_MM},
            {"path": "Shared/PrivacyInfo.xcprivacy", "buildPhase": "resources"},
        ],
        "info": {"path": "build/Keyboard-Info.plist", "properties": keyboard_info},
        "entitlements": {
            "path": "build/Keyboard.entitlements",
            "properties": {"com.apple.security.application-groups": ["$(WANXIANG_APP_GROUP)"]},
        },
        "settings": {
            "base": dict(common_settings, **{
                "PRODUCT_BUNDLE_IDENTIFIER": f"{bundle_prefix}.keyboard",
                "PRODUCT_NAME": "WanxiangKeyboard",
                "APPLICATION_EXTENSION_API_ONLY": "YES",
                "WANXIANG_APP_GROUP": app_group,
            }),
        },
        "dependencies": [
            {"sdk": "UIKit.framework"},
            {"sdk": "Foundation.framework"},
            ext_dep,
        ],
    }

    tests = {
        "type": "bundle.unit-test",
        "platform": "iOS",
        "sources": [
            {"path": "Tests/WXiOSTests.mm"},
            *[{"path": p} for p in ENGINE_MM],
            {"path": WORKSPACE_MM},
            {"path": "build/stage/rime-data", "type": "folder"},
        ],
        "info": {"path": "build/Tests-Info.plist", "properties": {
            "CFBundleName": "WanxiangIOSTests",
            "CFBundleExecutable": "$(EXECUTABLE_NAME)",
            "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
            "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
            "CFBundleShortVersionString": "$(MARKETING_VERSION)",
            "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
        }},
        "settings": {
            "base": dict(common_settings, **{
                "PRODUCT_BUNDLE_IDENTIFIER": f"{bundle_prefix}.tests",
                "PRODUCT_NAME": "WanxiangIOSTests",
                "WANXIANG_APP_GROUP": app_group,
            }),
        },
        "dependencies": [
            {"sdk": "XCTest.framework"},
            ext_dep,
        ],
    }

    return {
        "name": "WanxiangIOS",
        "options": {
            "deploymentTarget": {"iOS": deployment_target},
            "bundleIdPrefix": bundle_prefix.rsplit(".", 1)[0],
            "createIntermediateGroups": True,
        },
        "settings": {"base": {"CLANG_ENABLE_OBJC_ARC": "YES"}},
        "targets": {"WanxiangIOS": host, "WanxiangKeyboard": keyboard, "WanxiangIOSTests": tests},
        "schemes": {
            "WanxiangIOS": {
                "build": {
                    "targets": {
                        "WanxiangIOS": ["run", "profile", "archive", "analyze"],
                        "WanxiangIOSTests": ["test"],
                    }
                },
                "run": {"config": "Debug"},
                "test": {"config": "Debug", "targets": ["WanxiangIOSTests"]},
                "archive": {"config": "Release"},
            }
        },
    }


def write_spec(output_path, **kwargs):
    spec = build_spec(**kwargs)
    out = Path(output_path)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(spec, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=IOS_DIR / "WanxiangIOS.xcodegen.json")
    parser.add_argument("--bundle-prefix", default="im.wanxiang.ime.ios")
    parser.add_argument("--app-group", default="group.im.wanxiang.ime.ios")
    parser.add_argument("--team-id", default="")
    parser.add_argument("--open-access", action="store_true")
    args = parser.parse_args()
    write_spec(args.output, bundle_prefix=args.bundle_prefix, app_group=args.app_group,
               team_id=args.team_id, open_access=args.open_access)
    print(f"Wrote {args.output}")


if __name__ == "__main__":
    main()
