#!/usr/bin/env python3
"""Offline-testable unit tests for Apple build scripts and XcodeGen project specs.

Run from anywhere: python3 platforms/apple/scripts/test_apple_build.py
"""
import importlib.util
import io
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest

SCRIPTS_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPTS_DIR.parents[2]
PLATFORMS_DIR = REPO_ROOT / "platforms"


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


import sys
sys.path.insert(0, str(SCRIPTS_DIR))
import build_evo_sdk as sdk_builder  # noqa: E402
import stage_scheme as scheme_stage  # noqa: E402

mac_gen = load_module("mac_gen", PLATFORMS_DIR / "macos/scripts/generate_project.py")
ios_gen = load_module("ios_gen", PLATFORMS_DIR / "ios/scripts/generate_project.py")


def make_fake_lua_core(root):
    """Minimal tree with the exact anchor lines from pinned EVO Lua sources."""
    lua = Path(root) / "plugins/lua"
    (lua / "cmake").mkdir(parents=True)
    (lua / "src/lib").mkdir(parents=True)
    (lua / "cmake/LuaJIT.cmake").write_text(
        'if(CMAKE_CROSSCOMPILING AND NOT APPLE AND NOT WIN32)\n'
        '  find_program(luajit_host_cc NAMES cc gcc clang)\n'
        'else()\n'
        '  set(luajit_host_cc "${CMAKE_C_COMPILER}")\n'
        'endif()\n', encoding="utf-8")
    (lua / "cmake/BuildLuaJIT.cmake.in").write_text(
        'set(target_flags "@luajit_target_flags@ -fPIC")\n'
        '    string(APPEND target_flags " -mmacosx-version-min=${deployment_target}")\n'
        '  set(make_args "BUILDMODE=static" "CC=\\"@CMAKE_C_COMPILER@\\""\n'
        '                "XCFLAGS=-DLUAJIT_ENABLE_LUA52COMPAT")\n'
        '  list(APPEND make_args "TARGET_FLAGS=${target_flags}")\n'
        '    "@luajit_make@" -j2 ${make_args}\n', encoding="utf-8")
    (lua / "src/lib/lua.cc").write_text(
        'Lua::Lua() {\n  L_ = luaL_newstate();\n  if (L_) {\n'
        '    lua_pushcfunction(L_, &LuaImpl::pmain);\n'
        '    lua_call(L_, 0, 0);\n  }\n}\n', encoding="utf-8")
    return Path(root)


class BoostHeaderTests(unittest.TestCase):
    def test_extracts_only_headers_and_ignores_symlinks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            arc = root / "boost.tar.gz"
            with tarfile.open(arc, "w:gz") as t:
                for name, content in [
                    ("boost-1.92.0/libs/config/include/boost/version.hpp", b"#define BOOST_VERSION 109200"),
                    ("boost-1.92.0/libs/regex/include/boost/regex.hpp", b"// regex header"),
                ]:
                    info = tarfile.TarInfo(name)
                    info.size = len(content)
                    t.addfile(info, io.BytesIO(content))
                doc = tarfile.TarInfo("boost-1.92.0/libs/decimal/doc/modules/ROOT/examples")
                doc.type = tarfile.SYMTYPE
                doc.linkname = "../../../../examples"
                t.addfile(doc)
            out = root / "include"
            sdk_builder.extract_boost_headers(arc, out)
            self.assertTrue((out / "boost/version.hpp").is_file())
            self.assertTrue((out / "boost/regex.hpp").is_file())
            self.assertFalse((out.parent / "examples").exists())
            self.assertTrue(arc.is_file(), "Archive alongside include dir must not be deleted")


class ArArchiveTests(unittest.TestCase):
    def _pack_member(self, name, body):
        header = (
            f"{name:<16}"[:16] + f"{0:<12}"[:12] + f"{0:<6}"[:6] + f"{0:<6}"[:6]
            + f"{0o100644:<8}"[:8] + f"{len(body):<10}"[:10] + "`\n"
        ).encode("ascii")
        padded = body + (b"\n" if len(body) % 2 else b"")
        return header + padded

    def test_duplicate_and_bsd_long_names_preserved(self):
        raw = b"!<arch>\n"
        long_table = b"very_long_object_file_name_from_subdir_a.cc.o/\nsecond_long_object_name_b.cc.o/\n"
        raw += self._pack_member("//", long_table)
        raw += self._pack_member("dup.cc.o/", b"first-object")
        raw += self._pack_member("dup.cc.o/", b"second-object")
        long_name_bytes = b"very_long_object_file_name_from_subdir_a.cc.o\x00"
        long_body = long_name_bytes + b"third-object"
        raw += self._pack_member(f"#1/{len(long_name_bytes)}", long_body)
        raw += self._pack_member(f"/{len('very_long_object_file_name_from_subdir_a.cc.o/') + 1}", b"fourth-object")

        with tempfile.TemporaryDirectory() as tmp:
            arc = Path(tmp) / "test.a"
            arc.write_bytes(raw)
            members = list(sdk_builder.iter_ar_members(arc))
            bodies = [b for _, b in members]
            self.assertEqual(bodies, [b"first-object", b"second-object", b"third-object", b"fourth-object"])
            self.assertEqual(members[2][0], "very_long_object_file_name_from_subdir_a.cc.o")


class SourceLockTests(unittest.TestCase):
    def test_lock_manifest_valid(self):
        lock = sdk_builder.load_lock()
        self.assertEqual(lock["minimum_macos"], "13.0")
        self.assertEqual(lock["minimum_ios"], "15.0")
        for dep, info in lock["dependencies"].items():
            self.assertRegex(info["commit"], r"^[0-9a-f]{40}$")
        self.assertEqual(lock["model"]["filename"], "wanxiang-lts-zh-hans.dlm")
        self.assertTrue(all(u.startswith("https://") for u in lock["model"]["urls"]))
        self.assertRegex(lock["boost"]["sha256"], r"^[0-9a-f]{64}$")


class TarSafetyTests(unittest.TestCase):
    def test_rejects_traversal_and_symlinks(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bad = root / "bad.tar"
            with tarfile.open(bad, "w") as t:
                data = b"hello"
                info = tarfile.TarInfo("../escape.txt")
                info.size = len(data)
                t.addfile(info, io.BytesIO(data))
            with self.assertRaises(ValueError):
                sdk_builder.safe_extract_tar(bad, root / "out")

            sym = root / "sym.tar"
            with tarfile.open(sym, "w") as t:
                info = tarfile.TarInfo("link")
                info.type = tarfile.SYMTYPE
                info.linkname = "/etc/passwd"
                t.addfile(info)
            with self.assertRaises(ValueError):
                sdk_builder.safe_extract_tar(sym, root / "out2")


class LuaPatchTests(unittest.TestCase):
    def test_ios_patch_disables_jit_and_sets_ios_target(self):
        with tempfile.TemporaryDirectory() as tmp:
            core = make_fake_lua_core(tmp)
            sdk_builder.patch_lua_plugin(core, "ios")
            lua_dir = core / "plugins/lua"
            cmake = (lua_dir / "cmake/LuaJIT.cmake").read_text()
            tmpl = (lua_dir / "cmake/BuildLuaJIT.cmake.in").read_text()
            luacc = (lua_dir / "src/lib/lua.cc").read_text()
            self.assertIn('set(luajit_host_cc "${LUAJIT_HOST_CC}")', cmake)
            self.assertIn('"CC=\\"@LUAJIT_TARGET_CC@\\""', tmpl)
            self.assertIn("TARGET_SYS=iOS", tmpl)
            self.assertIn("LUAJIT_DISABLE_JIT", tmpl)
            self.assertIn("miphoneos-version-min", tmpl)
            self.assertNotIn("mmacosx-version-min", tmpl)
            self.assertIn("libluajit.a", tmpl)
            self.assertIn("jit.off(true, true)", luacc)

    def test_macos_patch_keeps_macos_min_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            core = make_fake_lua_core(tmp)
            sdk_builder.patch_lua_plugin(core, "macos")
            tmpl = (core / "plugins/lua/cmake/BuildLuaJIT.cmake.in").read_text()
            self.assertIn("mmacosx-version-min", tmpl)
            self.assertNotIn("TARGET_SYS=iOS", tmpl)
            self.assertIn("LUAJIT_DISABLE_JIT", tmpl)
            lua_cmake = (core / "plugins/lua/cmake/LuaJIT.cmake").read_text()
            self.assertIn('set(luajit_host_cc "${CMAKE_C_COMPILER}")', lua_cmake)

    def test_anchor_drift_fails_loudly(self):
        with tempfile.TemporaryDirectory() as tmp:
            core = make_fake_lua_core(tmp)
            p = core / "plugins/lua/cmake/LuaJIT.cmake"
            p.write_text("set(luajit_host_cc something_else)\n")
            with self.assertRaises(RuntimeError):
                sdk_builder.patch_lua_plugin(core, "ios")


class SchemeStageTests(unittest.TestCase):
    def valid_map(self):
        tool = scheme_stage.load_upstream_scheme_tool()
        m = {r: b"x" for r in tool.REQUIRED}
        m["default.yaml"] = b"schema_list:\n  - schema: wanxiang\n"
        m["wanxiang.schema.yaml"] = b"engine:\n  input_types: [all]\n"
        return m

    def test_valid_stage(self):
        with tempfile.TemporaryDirectory() as tmp:
            m = self.valid_map()
            manifest = scheme_stage.stage_from_file_map(m, tmp, {"commit": "1" * 40})
            out = Path(tmp)
            self.assertEqual(manifest["files"], len(m))
            self.assertTrue((out / "rime-data/default.yaml").is_file())
            self.assertTrue((out / "rime-scheme-manifest.json").is_file())

    def test_rejects_custom_yaml_and_bad_default(self):
        m = self.valid_map()
        m["wanxiang.custom.yaml"] = b"patch:"
        with self.assertRaises(ValueError):
            scheme_stage.validate_staged_files(m)

        m2 = self.valid_map()
        m2["default.yaml"] = b"schema_list:\n  - schema: other\n"
        with self.assertRaises(Exception):
            scheme_stage.validate_staged_files(m2)


class ProjectSpecTests(unittest.TestCase):
    ALLOWED_TARGET_KEYS = {
        "type", "platform", "sources", "info", "entitlements", "settings", "dependencies",
        "scheme", "configFiles", "attributes", "supportedDestinations", "destinationFilters",
    }
    ALLOWED_SPEC_TOP = {
        "name", "options", "settings", "targets", "schemes", "attributes", "configs",
        "configFiles", "settingGroups", "fileGroups", "groupOrdering", "packages",
    }

    def validate_spec_common(self, spec, platform_dir, header_dir_for_sources):
        self.assertTrue(set(spec).issubset(self.ALLOWED_SPEC_TOP), f"Unknown spec keys: {set(spec) - self.ALLOWED_SPEC_TOP}")
        self.assertNotIn("resources", spec)
        for name, target in spec["targets"].items():
            with self.subTest(target=name):
                self.assertNotIn("resources", target)
                self.assertTrue(set(target).issubset(self.ALLOWED_TARGET_KEYS | {"postBuildScripts", "preBuildScripts"}),
                                f"Unexpected keys: {set(target) - self.ALLOWED_TARGET_KEYS}")
                self.assertIn(target["type"], {"application", "app-extension", "bundle.unit-test"})
                self.assertIn("info", target)
                # plistlib.dumps checks all plist property types are serializable.
                plistlib.dumps(target["info"]["properties"])
                self.assertIn("CFBundleExecutable", target["info"]["properties"],
                              f"{name} missing CFBundleExecutable for bundle/plist")
                self.assertIn("CFBundlePackageType", target["info"]["properties"])
                if "entitlements" in target:
                    plistlib.dumps(target["entitlements"]["properties"])
                for src in target["sources"]:
                    p = src["path"]
                    if isinstance(src, dict) and src.get("type") == "folder":
                        self.assertTrue(src.get("buildPhase") in (None, "resources"))
                    # Generated artifacts live under build/, source code must exist now.
                    if not p.startswith("build/"):
                        full = (platform_dir / p).resolve()
                        self.assertTrue(full.exists(), f"Source path missing: {full}")
                        if full.is_dir():
                            for child in full.rglob("*"):
                                self.assertNotIn(child.name, {"Info.plist", "Host.entitlements", "Keyboard.entitlements"},
                                                 f"Plist accidentally inside folder source {p}")

    def test_macos_spec(self):
        spec = mac_gen.build_spec()
        self.validate_spec_common(spec, PLATFORMS_DIR / "macos", PLATFORMS_DIR / "macos")
        app = spec["targets"]["WanxiangMac"]
        info = app["info"]["properties"]
        modes = info["ComponentInputModeDict"]["tsInputModeListKey"]
        hans = "im.wanxiang.ime.macos.Hans"
        self.assertEqual(info["ComponentInputModeDict"]["tsVisibleInputModeOrderedArrayKey"][0], hans)
        self.assertTrue(modes[hans]["tsInputModeDefaultStateKey"])
        self.assertFalse(modes["im.wanxiang.ime.macos.Hant"]["tsInputModeDefaultStateKey"])
        self.assertEqual(info["InputMethodServerControllerClass"], "WXInputController")
        ctrl_src = (PLATFORMS_DIR / "macos/Sources/WXInputController.mm").read_text()
        self.assertIn("@implementation WXInputController", ctrl_src)

        isrc = (PLATFORMS_DIR / "macos/Sources/WXInputSource.mm").read_text()
        self.assertIn(f'@"{info["TISInputSourceID"]}"', isrc)
        self.assertIn(f'@"{hans}"', isrc)
        self.assertEqual(info["LSUIElement"], True)

    def test_ios_spec(self):
        spec = ios_gen.build_spec()
        self.validate_spec_common(spec, PLATFORMS_DIR / "ios", PLATFORMS_DIR / "ios")
        host = spec["targets"]["WanxiangIOS"]
        kb = spec["targets"]["WanxiangKeyboard"]
        tests = spec["targets"]["WanxiangIOSTests"]
        self.assertEqual(host["type"], "application")
        self.assertEqual(kb["type"], "app-extension")
        self.assertEqual(tests["type"], "bundle.unit-test")

        for target in (host, kb):
            props = target["entitlements"]["properties"]
            self.assertEqual(props["com.apple.security.application-groups"], ["$(WANXIANG_APP_GROUP)"])
            self.assertEqual(target["info"]["properties"]["WXAppGroupIdentifier"], "$(WANXIANG_APP_GROUP)")
            self.assertTrue(target["settings"]["base"]["WANXIANG_APP_GROUP"])

        self.assertEqual(kb["settings"]["base"]["APPLICATION_EXTENSION_API_ONLY"], "YES")
        ns = kb["info"]["properties"]["NSExtension"]
        self.assertEqual(ns["NSExtensionPointIdentifier"], "com.apple.keyboard-service")
        self.assertEqual(ns["NSExtensionPrincipalClass"], "WXKeyboardViewController")
        self.assertIsInstance(ns["NSExtensionAttributes"]["RequestsOpenAccess"], bool)
        self.assertFalse(ns["NSExtensionAttributes"]["RequestsOpenAccess"])
        kb_src = (PLATFORMS_DIR / "ios/Keyboard/WXKeyboardViewController.h").read_text()
        self.assertIn("@interface WXKeyboardViewController", kb_src)
        self.assertIn({"target": "WanxiangKeyboard"}, host["dependencies"])
        self.assertIn("WXSceneDelegate", plistlib.dumps(host["info"]["properties"]).decode())

        open_spec = ios_gen.build_spec(open_access=True)
        self.assertTrue(open_spec["targets"]["WanxiangKeyboard"]["info"]["properties"]
                        ["NSExtension"]["NSExtensionAttributes"]["RequestsOpenAccess"])

    def test_xcconfig_and_entitlements_plists_valid_xml(self):
        for rel in [
            "ios/Shared/PrivacyInfo.xcprivacy",
            "macos/pkg/component.plist",
        ]:
            data = (PLATFORMS_DIR / rel).read_bytes()
            parsed = plistlib.loads(data)
            self.assertIsInstance(parsed, (dict, list), rel)
            if rel.endswith(".xcprivacy"):
                self.assertFalse(parsed["NSPrivacyTracking"])
                self.assertEqual(parsed["NSPrivacyCollectedDataTypes"], [])
                self.assertTrue(parsed["NSPrivacyAccessedAPITypes"])


class ShellAndDocTests(unittest.TestCase):
    def test_bash_syntax(self):
        bash = shutil.which("bash")
        if not bash:
            self.skipTest("bash not available")
        scripts = list((PLATFORMS_DIR / "macos/scripts").glob("*.sh"))
        scripts += list((PLATFORMS_DIR / "ios/scripts").glob("*.sh"))
        scripts.append(PLATFORMS_DIR / "macos/pkg/scripts/postinstall")
        for script in scripts:
            result = subprocess.run([bash, "-n", str(script)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"{script}: {result.stderr}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
