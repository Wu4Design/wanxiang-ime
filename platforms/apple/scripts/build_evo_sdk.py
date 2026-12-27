#!/usr/bin/env python3
"""Build a static, merged-plugin librime-evo SDK for macOS or iOS from pinned sources.

Produces one merged static archive (librime + Lua + LuaJIT + Octagram + leveldb +
marisa + yaml-cpp) per platform slice so Xcode targets only need one library.
LuaJIT JIT is disabled on Apple platforms so Hardened Runtime / iOS W^X never
encounter executable code pages.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

REPO_ROOT = Path(__file__).resolve().parents[3]
DEFAULT_LOCK = REPO_ROOT / "shared/manifests/apple-evo-sources.json"

DEPS_NAMES = {"leveldb": "libleveldb.a", "marisa-trie": "libmarisa.a", "yaml-cpp": "libyaml-cpp.a"}


def sha256_file(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def load_lock(path=DEFAULT_LOCK):
    lock = json.loads(Path(path).read_text(encoding="utf-8"))
    if lock.get("schema_version") != 1:
        raise ValueError("Unsupported apple-evo-sources.json schema_version")
    for key in ("evo", "lua", "luajit", "octagram", "scheme"):
        item = lock["sources"][key]
        if not (isinstance(item["commit"], str) and len(item["commit"]) == 40):
            raise ValueError(f"Invalid commit pin for {key}")
        if len(item["sha256_tarball"]) != 64:
            raise ValueError(f"Invalid tarball sha256 for {key}")
    return lock


def run(args, cwd=None, env=None, check=True):
    cmd = [str(a) for a in args]
    result = subprocess.run(cmd, cwd=cwd, env=env, text=True, capture_output=True)
    if check and result.returncode != 0:
        tail = (result.stdout + "\n" + result.stderr)[-6000:]
        raise RuntimeError(f"Command failed ({result.returncode}): {' '.join(cmd)}\n{tail}")
    return result


def download(urls, dest, expected_sha256):
    dest.parent.mkdir(parents=True, exist_ok=True)
    errors = []
    for url in urls:
        partial = dest.with_suffix(dest.suffix + ".part")
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "wanxiang-apple-build"})
            with urllib.request.urlopen(request, timeout=180) as response, open(partial, "wb") as out:
                shutil.copyfileobj(response, out, length=1024 * 1024)
            actual = sha256_file(partial)
            if actual != expected_sha256:
                raise ValueError(f"SHA256 mismatch for {url}: got {actual}, expected {expected_sha256}")
            partial.replace(dest)
            return dest
        except Exception as exc:  # network retries across mirrors are expected
            errors.append(f"{url}: {exc}")
            partial.unlink(missing_ok=True)
    raise RuntimeError("All downloads failed:\n" + "\n".join(errors))


def safe_extract_tar(archive, dest_dir):
    """Extract tar archive rejecting absolute paths, traversal and link entries."""
    dest_dir = Path(dest_dir)
    dest_dir.mkdir(parents=True, exist_ok=True)
    root = dest_dir.resolve()
    with tarfile.open(archive, "r:*") as tar:
        members = tar.getmembers()
        for m in members:
            rel = Path(m.name)
            if rel.is_absolute() or ".." in rel.parts or "\\" in m.name:
                raise ValueError(f"Unsafe tar member: {m.name}")
            target = (root / rel).resolve()
            if not str(target).startswith(str(root) + os.sep) and target != root:
                raise ValueError(f"Tar member escapes destination: {m.name}")
            if m.issym() or m.islnk() or m.isdev():
                raise ValueError(f"Link/device entries disallowed in source tarball: {m.name}")
        tar.extractall(dest_dir, members=members)


def fetch_codeload_source(repo, commit, sha256, cache_dir):
    """Download and extract a codeload tarball with SHA256 pin, verified once per cache."""
    target = Path(cache_dir) / f"{repo.replace('/', '_')}-{commit}"
    marker = target / ".source-verified"
    if marker.is_file() and marker.read_text(encoding="utf-8").strip() == sha256:
        return target
    downloads = Path(cache_dir) / "_downloads"
    archive = downloads / f"{repo.replace('/', '_')}-{commit}.tar.gz"
    if not archive.is_file() or sha256_file(archive) != sha256:
        urls = [
            f"https://codeload.github.com/{repo}/tar.gz/{commit}",
            f"https://ghproxy.net/https://github.com/{repo}/archive/{commit}.tar.gz",
        ]
        download(urls, archive, sha256)
    staging = Path(cache_dir) / f".extract-{repo.replace('/', '_')}-{os.getpid()}"
    if staging.exists():
        shutil.rmtree(staging)
    safe_extract_tar(archive, staging)
    roots = [p for p in staging.iterdir() if p.is_dir()]
    if len(roots) != 1 or not (roots[0] / ("CMakeLists.txt" if repo != "LuaJIT/LuaJIT" else "Makefile")).exists():
        raise RuntimeError(f"Unexpected archive layout for {repo} {commit}")
    if target.exists():
        shutil.rmtree(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(roots[0]), str(target))
    shutil.rmtree(staging, ignore_errors=True)
    marker.write_text(sha256 + "\n", encoding="utf-8")
    return target


def fetch_git_source(repo, commit, cache_dir):
    """Fetch an exact git commit (for dependency gitlinks) and verify HEAD matches."""
    target = Path(cache_dir) / f"{repo.replace('/', '_')}-{commit}"
    if (target / ".git").is_dir():
        head = run(["git", "rev-parse", "HEAD"], cwd=target).stdout.strip()
        if head == commit:
            return target
    staging = Path(cache_dir) / f".git-{repo.replace('/', '_')}-{os.getpid()}"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)
    urls = [f"https://github.com/{repo}.git", f"https://ghproxy.net/https://github.com/{repo}.git"]
    errors = []
    for url in urls:
        try:
            run(["git", "init", "-q"], cwd=staging)
            run(["git", "remote", "remove", "origin"], cwd=staging, check=False)
            run(["git", "remote", "add", "origin", url], cwd=staging)
            run(["git", "-c", "http.version=HTTP/1.1", "fetch", "--depth", "1", "--no-tags", "origin", commit],
                cwd=staging)
            run(["git", "checkout", "-q", "--detach", "FETCH_HEAD"], cwd=staging)
            head = run(["git", "rev-parse", "HEAD"], cwd=staging).stdout.strip()
            if head != commit:
                raise ValueError(f"HEAD {head} != pinned {commit}")
            if target.exists():
                shutil.rmtree(target)
            shutil.move(str(staging), str(target))
            return target
        except Exception as exc:
            errors.append(f"{url}: {exc}")
    shutil.rmtree(staging, ignore_errors=True)
    raise RuntimeError(f"Could not fetch {repo}@{commit}:\n" + "\n".join(errors))


def replace_once(text, old, new):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected exactly one anchor, found {count}: {old}")
    return text.replace(old, new, 1)


def patch_lua_plugin(core_dir, platform):
    """Patch EVO Lua plugin build for static Apple targets; returns patch digest info.

    platform: 'macos' or 'ios'.
    """
    plugin = Path(core_dir) / "plugins/lua"
    cmake_path = plugin / "cmake/LuaJIT.cmake"
    lua_cmake = cmake_path.read_text(encoding="utf-8")
    if platform == "ios":
        lua_cmake = replace_once(
            lua_cmake,
            'set(luajit_host_cc "${CMAKE_C_COMPILER}")',
            'set(luajit_host_cc "${LUAJIT_HOST_CC}")',
        )
        cmake_path.write_text(lua_cmake, encoding="utf-8")

    tmpl_path = plugin / "cmake/BuildLuaJIT.cmake.in"
    tmpl = tmpl_path.read_text(encoding="utf-8")
    tmpl = replace_once(tmpl, '"CC=\\"@CMAKE_C_COMPILER@\\""', '"CC=\\"@LUAJIT_TARGET_CC@\\""')
    if platform == "ios":
        tmpl = replace_once(
            tmpl,
            'string(APPEND target_flags " -mmacosx-version-min=${deployment_target}")',
            'string(APPEND target_flags " -miphoneos-version-min=${deployment_target}")',
        )
        tmpl = replace_once(
            tmpl,
            'list(APPEND make_args "TARGET_FLAGS=${target_flags}")',
            'if("@CMAKE_SYSTEM_NAME@" STREQUAL "iOS")\n'
            '    list(APPEND make_args "TARGET_SYS=iOS")\n'
            '  endif()\n'
            '  list(APPEND make_args "TARGET_FLAGS=${target_flags}")',
        )
    tmpl = replace_once(
        tmpl,
        '"XCFLAGS=-DLUAJIT_ENABLE_LUA52COMPAT"',
        '"XCFLAGS=-DLUAJIT_ENABLE_LUA52COMPAT -DLUAJIT_DISABLE_JIT"',
    )
    make_cmd = '"@luajit_make@" -j2 ${make_args}'
    tmpl = replace_once(tmpl, make_cmd, make_cmd + " libluajit.a")
    tmpl_path.write_text(tmpl, encoding="utf-8")

    lua_cc_path = plugin / "src/lib/lua.cc"
    lua_cc = lua_cc_path.read_text(encoding="utf-8")
    lua_cc = replace_once(
        lua_cc,
        "    lua_call(L_, 0, 0);",
        '    lua_call(L_, 0, 0);\n'
        '    luaL_dostring(L_, "if jit then jit.off(true, true) end\\n");',
    )
    lua_cc_path.write_text(lua_cc, encoding="utf-8")

    return {
        "luajit_cmake_sha256": hashlib.sha256(lua_cmake.encode()).hexdigest(),
        "build_luajit_template_sha256": hashlib.sha256(tmpl.encode()).hexdigest(),
        "lua_cc_sha256": hashlib.sha256(lua_cc.encode()).hexdigest(),
    }


def extract_boost_headers(archive, boost_include):
    """Extract ONLY regular header files under libs/*/include/boost/... (skips links/docs)."""
    from pathlib import PurePosixPath
    boost_include = Path(boost_include)
    if boost_include.exists():
        shutil.rmtree(boost_include)
    boost_include.mkdir(parents=True, exist_ok=True)
    count = 0
    with tarfile.open(archive, "r:*") as tar:
        for m in tar.getmembers():
            if not m.isfile():
                continue  # never extract symlinks, hardlinks or devices
            rel = PurePosixPath(m.name)
            if rel.is_absolute() or ".." in rel.parts or "\\" in m.name:
                raise ValueError(f"Unsafe path in Boost archive: {m.name}")
            parts = rel.parts
            try:
                inc_idx = next(i for i, part in enumerate(parts)
                               if part == "include" and i + 1 < len(parts)
                               and parts[i + 1] == "boost" and "libs" in parts[:i])
            except StopIteration:
                continue
            target_rel = Path(*parts[inc_idx + 1:])  # starts with boost/...
            target = boost_include / target_rel
            target.parent.mkdir(parents=True, exist_ok=True)
            src = tar.extractfile(m)
            if src is None:
                raise RuntimeError(f"Cannot read member {m.name}")
            target.write_bytes(src.read())
            count += 1
    if count == 0 or not (boost_include / "boost/version.hpp").is_file():
        raise RuntimeError(f"Boost headers were not assembled (extracted {count} files)")
    return boost_include


def prepare_boost(work_dir, boost_info):
    boost_include = Path(work_dir) / "boost/include"
    if (boost_include / "boost/version.hpp").is_file():
        return boost_include
    archive = Path(work_dir) / "boost.tar.xz"
    if not archive.is_file() or sha256_file(archive) != boost_info["sha256"]:
        urls = [boost_info["url"], "https://ghproxy.net/" + boost_info["url"]]
        download(urls, archive, boost_info["sha256"])
    return extract_boost_headers(archive, boost_include)


def sdk_path(sdk):
    return run(["xcrun", "--sdk", sdk, "--show-sdk-path"]).stdout.strip()


def write_wrapper(path, body_lines):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("#!/bin/sh\n" + "\n".join(body_lines) + "\n", encoding="utf-8")
    path.chmod(0o755)
    return path


def verify_host_compiler(host_cc, work_dir):
    probe = Path(work_dir) / "host-pointer-size.c"
    exe = Path(work_dir) / "host-pointer-size"
    probe.write_text('#include <stdio.h>\nint main(void){printf("%zu\\n", sizeof(void*));return 0;}\n',
                     encoding="utf-8")
    run([host_cc, probe, "-o", exe])
    out = run([exe]).stdout.strip()
    if out != "8":
        raise RuntimeError(f"LuaJIT host compiler pointer size is {out} bytes, expected 8")


def parallel_jobs():
    env_val = os.environ.get("CMAKE_BUILD_PARALLEL_LEVEL")
    if env_val:
        return env_val
    return str(max(1, min(8, os.cpu_count() or 2)))


def build_dependency(dep_name, src_dir, prefix, platform, sdk, archs, deployment_target, extra_cmake_args):
    build_dir = prefix.parent / f"build-{platform}-{dep_name}"
    if build_dir.exists():
        shutil.rmtree(build_dir)
    common = [
        "cmake", "-S", src_dir, "-B", build_dir, "-G", "Ninja",
        "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
        f"-DCMAKE_BUILD_TYPE=Release",
        f"-DCMAKE_INSTALL_PREFIX={prefix}",
        "-DCMAKE_INSTALL_LIBDIR=lib",
        "-DBUILD_SHARED_LIBS=OFF",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
    ]
    if platform == "macos":
        common += [
            f"-DCMAKE_OSX_SYSROOT={sdk}",
            "-DCMAKE_OSX_ARCHITECTURES=" + ";".join(archs),
            f"-DCMAKE_OSX_DEPLOYMENT_TARGET={deployment_target}",
        ]
    else:
        common += [
            "-DCMAKE_SYSTEM_NAME=iOS",
            f"-DCMAKE_OSX_SYSROOT={sdk}",
            "-DCMAKE_OSX_ARCHITECTURES=" + ";".join(archs),
            f"-DCMAKE_OSX_DEPLOYMENT_TARGET={deployment_target}",
            "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY",
        ]
    if dep_name == "leveldb":
        common += [
            "-DLEVELDB_BUILD_TESTS=OFF", "-DLEVELDB_BUILD_BENCHMARKS=OFF",
            "-DHAVE_CRC32C=FALSE", "-DHAVE_SNAPPY=FALSE", "-DHAVE_ZSTD=FALSE", "-DHAVE_TCMALLOC=FALSE",
        ]
    elif dep_name == "marisa-trie":
        common += ["-DBUILD_TESTING=OFF", "-DENABLE_TOOLS=OFF"]
    elif dep_name == "yaml-cpp":
        common += ["-DYAML_CPP_BUILD_CONTRIB=OFF", "-DYAML_CPP_BUILD_TESTS=OFF",
                   "-DYAML_CPP_BUILD_TOOLS=OFF", "-DYAML_CPP_BUILD_SHARED_LIBS=OFF"]
    run(common + [str(a) for a in extra_cmake_args])
    run(["cmake", "--build", build_dir, "--parallel", parallel_jobs(), "--target", "install"])


def iter_ar_members(archive_path):
    """Yield (member_name, data_bytes) sequentially for Unix ar archives.

    Handles BSD extended names (`#1/<len>`) and the `//` long-name table, and never
    loses duplicate member names (unlike `ar -x` into one directory).
    """
    raw = Path(archive_path).read_bytes()
    if not raw.startswith(b"!<arch>\n"):
        raise ValueError(f"Not an ar archive: {archive_path}")
    pos = 8
    long_names = b""
    offset = 0
    while pos + 60 <= len(raw):
        header = raw[pos:pos + 60]
        pos += 60
        if header[58:60] != b"`\n":
            raise ValueError(f"Corrupt ar header in {archive_path}")
        raw_name = header[0:16].decode("utf-8", errors="replace").strip()
        try:
            size = int(header[48:58].decode("ascii").strip())
        except ValueError as exc:
            raise ValueError(f"Invalid member size in {archive_path}") from exc
        data = raw[pos:pos + size]
        pos += size + (size % 2)  # members are 2-byte aligned

        name = raw_name
        body = data
        if raw_name.startswith("#1/"):
            name_len = int(raw_name[3:])
            name = data[:name_len].decode("utf-8", errors="replace").rstrip("\x00")
            body = data[name_len:]
        elif raw_name == "//":
            long_names = data
            continue
        elif raw_name in ("/", "__.SYMDEF", "__.SYMDEF SORTED") or raw_name.startswith("__.SYMDEF"):
            continue  # archive symbol index regenerated by ranlib
        elif raw_name.startswith("/") and raw_name[1:].isdigit():
            off = int(raw_name[1:])
            end = long_names.find(b"/\n", off)
            if end < 0:
                end = long_names.find(b"\x00", off)
            name = long_names[off:end if end >= 0 else len(long_names)].decode("utf-8", errors="replace")
        elif name.endswith("/"):
            name = name[:-1]
        yield name, body
        offset += size


def merge_archives(archives, output_archive, scratch_dir):
    """Combine static archives with unique member filenames; never drops duplicates."""
    output_archive = Path(output_archive)
    output_archive.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(scratch_dir) / "merged-objects"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)
    seq = 0
    for lib_label, archive in archives:
        lib_label = re.sub(r"[^A-Za-z0-9_-]", "_", lib_label)
        for name, body in iter_ar_members(archive):
            if not body:
                continue
            if name.endswith("/"):
                name = name[:-1]
            if not name.endswith(".o"):
                name += ".o"
            base = Path(name).name
            out_obj = staging / f"{seq:05d}_{lib_label}__{base}"
            out_obj.write_bytes(body)
            seq += 1
    objects = sorted(str(p) for p in staging.glob("*.o"))
    if not objects:
        raise RuntimeError("Merged archive would have no object files")
    if output_archive.exists():
        output_archive.unlink()
    batch = 300
    for start in range(0, len(objects), batch):
        run(["xcrun", "ar", "-q", output_archive, *objects[start:start + batch]])
    run(["xcrun", "ranlib", output_archive])
    info = run(["lipo", "-info", output_archive]).stdout.strip()
    return info


def link_probe(archive, include_dir, output_dir, platform, sdk, sdk_name, archs, deployment_target):
    output_dir = Path(output_dir)
    output_dir.mkdir(parents=True, exist_ok=True)
    probe_src = output_dir / "probe.cc"
    probe_src.write_text(
        '#include <rime_api.h>\n'
        'extern "C" RimeApi* rime_get_api(void);\n'
        'extern "C" unsigned long wanxiang_probe_symbol(void) {\n'
        '  RimeApi* api = rime_get_api();\n'
        '  return api && api->get_version ? (unsigned long)api->get_version()[0] : 0;\n'
        '}\n',
        encoding="utf-8",
    )
    # Per-arch verification avoids cross-arch flag ambiguity for fat archives.
    outputs = []
    for arch in archs:
        dylib = output_dir / f"libprobe-{arch}.dylib"
        if platform == "macos":
            min_flag = f"-mmacosx-version-min={deployment_target}"
        elif sdk_name == "iphonesimulator":
            min_flag = f"-mios-simulator-version-min={deployment_target}"
        else:
            min_flag = f"-miphoneos-version-min={deployment_target}"
        run(["xcrun", "clang++", "-std=c++17", "-dynamiclib", "-all_load",
             "-arch", arch, f"-isysroot={sdk}", min_flag,
             f"-I{include_dir}", probe_src, archive,
             "-framework", "Foundation", "-o", dylib])
        run(["otool", "-L", dylib])
        outputs.append(str(dylib))
    return outputs


def build_slice(kind, args, lock):
    """kind: 'macos', 'ios-device' or 'ios-sim'. Returns manifest dict."""
    if sys.platform != "darwin":
        raise RuntimeError("EVO SDK cross-compilation requires a macOS host (Xcode).")
    platform = "macos" if kind == "macos" else "ios"
    sdk_name = {"macos": "macosx", "ios-device": "iphoneos", "ios-sim": "iphonesimulator"}[kind]
    archs = [a for a in args.archs.split(";") if a]
    deployment_target = (lock["minimum_macos"] if platform == "macos" else lock["minimum_ios"])
    if args.deployment_target:
        deployment_target = args.deployment_target
    output = Path(args.output).resolve()
    if output.exists():
        if not args.force:
            raise RuntimeError(f"Output directory exists (pass --force to replace): {output}")
        shutil.rmtree(output)
    work_root = Path(args.work_dir).resolve() if args.work_dir else output.parent / f".work-{kind}"
    work_root.mkdir(parents=True, exist_ok=True)
    sources_cache = work_root / "sources"

    src = lock["sources"]
    core_src = fetch_codeload_source(src["evo"]["repository"], src["evo"]["commit"],
                                     src["evo"]["sha256_tarball"], sources_cache)
    lua_src = fetch_codeload_source(src["lua"]["repository"], src["lua"]["commit"],
                                    src["lua"]["sha256_tarball"], sources_cache)
    luajit_src = fetch_codeload_source(src["luajit"]["repository"], src["luajit"]["commit"],
                                       src["luajit"]["sha256_tarball"], sources_cache)
    oct_src = fetch_codeload_source(src["octagram"]["repository"], src["octagram"]["commit"],
                                    src["octagram"]["sha256_tarball"], sources_cache)

    # Each slice needs an isolated copy of core + plugins so patches never collide across slices.
    core = work_root / f"core-{platform}-{'-'.join(archs)}"
    if core.exists():
        shutil.rmtree(core)
    shutil.copytree(core_src, core, symlinks=False)
    for dest_rel, source_dir in (("plugins/lua", lua_src), ("plugins/octagram", oct_src)):
        dest = core / dest_rel
        if dest.exists():
            shutil.rmtree(dest)
        shutil.copytree(source_dir, dest)
    luajit_dest = core / "plugins/lua/thirdparty/luajit"
    if luajit_dest.exists():
        shutil.rmtree(luajit_dest)
    shutil.copytree(luajit_src, luajit_dest)

    # Dependency commits in the lock were verified against EVO's deps/ gitlinks at lock creation.
    deps_src = {name: fetch_git_source(dep["repository"], dep["commit"], sources_cache)
                for name, dep in lock["dependencies"].items()}

    patch_info = patch_lua_plugin(core, platform)
    boost_include = prepare_boost(work_root / "boost-cache", lock["boost"])
    sysroot = sdk_path(sdk_name)

    prefix = work_root / f"deps-prefix-{platform}-{sdk_name}-{'-'.join(archs)}"
    for name in ("leveldb", "marisa-trie", "yaml-cpp"):
        build_dependency(name, deps_src[name], prefix, platform, sysroot, archs, deployment_target, [])

    build_dir = work_root / f"evo-build-{platform}-{sdk_name}-{'-'.join(archs)}"
    if build_dir.exists():
        shutil.rmtree(build_dir)

    dep_flags = []
    for name, lib_name in DEPS_NAMES.items():
        variable = {"leveldb": "LevelDb", "marisa-trie": "Marisa", "yaml-cpp": "YamlCpp"}[name]
        lib_path = prefix / "lib" / lib_name
        if not lib_path.is_file():
            raise RuntimeError(f"Missing built dependency archive: {lib_path}")
        dep_flags += [
            f"-D{variable}_INCLUDE_PATH={prefix / 'include'}",
            f"-D{variable}_LIBRARY={lib_path}",
        ]
    dep_flags.append(f"-DYamlCpp_NEW_API={prefix / 'include'}")

    target_cc_wrapper = None
    host_cc_wrapper = None
    if platform == "ios":
        min_flag = f"-miphoneos-version-min={deployment_target}" if sdk_name == "iphoneos" \
            else f"-mios-simulator-version-min={deployment_target}"
        target_cc_wrapper = write_wrapper(
            work_root / f"luajit-cc-{sdk_name}.sh",
            [f'exec /usr/bin/clang -isysroot "{sysroot}" {min_flag} "$@"'],
        )
        host_cc_wrapper = write_wrapper(work_root / "luajit-host-cc.sh", ['exec /usr/bin/clang "$@"'])
        verify_host_compiler(host_cc_wrapper, work_root / "host-probe")

    install_dir = work_root / "evo-install" / f"{platform}-{sdk_name}-{'-'.join(archs)}"
    cmake_args = [
        "cmake", "-S", core, "-B", build_dir, "-G", "Ninja",
        "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
        "-DCMAKE_BUILD_TYPE=Release",
        "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
        "-DBUILD_SHARED_LIBS=OFF", "-DBUILD_STATIC=ON",
        "-DBUILD_MERGED_PLUGINS=ON", "-DENABLE_EXTERNAL_PLUGINS=OFF",
        "-DBUILD_TEST=OFF", "-DBUILD_TOOLS=OFF", "-DBUILD_DATA=OFF",
        "-DALSO_LOG_TO_STDERR=OFF",
        "-DCMAKE_INSTALL_LIBDIR=lib",
        f"-DCMAKE_INSTALL_PREFIX={install_dir}",
        f"-DBoost_INCLUDE_DIR={boost_include}", f"-DBoost_INCLUDE_DIRS={boost_include}",
        "-DBoost_NO_BOOST_CMAKE=TRUE", "-DBoost_NO_SYSTEM_PATHS=TRUE",
        f"-DCMAKE_C_FLAGS=-DBOOST_ALL_NO_EMBEDDED_GDB_SCRIPTS",
        f"-DCMAKE_CXX_FLAGS=-DBOOST_ALL_NO_EMBEDDED_GDB_SCRIPTS",
        *dep_flags,
    ]
    if platform == "macos":
        cmake_args += [
            f"-DCMAKE_OSX_SYSROOT={sysroot}",
            "-DCMAKE_OSX_ARCHITECTURES=" + ";".join(archs),
            f"-DCMAKE_OSX_DEPLOYMENT_TARGET={deployment_target}",
        ]
    else:
        cmake_args += [
            "-DCMAKE_SYSTEM_NAME=iOS",
            f"-DCMAKE_OSX_SYSROOT={sysroot}",
            "-DCMAKE_OSX_ARCHITECTURES=" + ";".join(archs),
            f"-DCMAKE_OSX_DEPLOYMENT_TARGET={deployment_target}",
            "-DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY",
            f"-DLUAJIT_TARGET_CC={target_cc_wrapper}",
            f"-DLUAJIT_HOST_CC={host_cc_wrapper}",
        ]

    env = dict(os.environ, RIME_PLUGINS="lua octagram")
    run(cmake_args, env=env)
    run(["cmake", "--build", build_dir, "--parallel", parallel_jobs(), "--target", "rime-static"], env=env)
    run(["cmake", "--install", build_dir], env=env)

    install_prefix = install_dir
    rime_a = install_prefix / "lib/librime.a"
    if not rime_a.is_file():
        matches = list(build_dir.rglob("librime.a"))
        if len(matches) != 1:
            raise RuntimeError("Could not locate built librime.a")
        rime_a = matches[0]

    header_src = install_prefix / "include/rime_api.h"
    if not header_src.is_file():
        header_src = core / "src/rime_api.h"
    header_text = header_src.read_text(encoding="utf-8")
    for macro in ("#define RIME_EVO_CODE_CHOICES 1", "#define RIME_EVO_SETTINGS 1",
                  "#define RIME_EVO_CODE_CHOICE_DETAILS 1"):
        if macro not in header_text:
            raise RuntimeError(f"EVO header missing required API macro: {macro}")

    output.mkdir(parents=True)
    (output / "include").mkdir()
    shutil.copy2(header_src, output / "include/rime_api.h")
    merged_a = output / "lib/libWanxiangRime.a"
    archives = [("rime", rime_a)] + [(name, prefix / "lib" / lib_name)
                                     for name, lib_name in DEPS_NAMES.items()]
    lipo_info = merge_archives(archives, merged_a, work_root)
    probes = link_probe(merged_a, output / "include", work_root / f"probe-{platform}-{sdk_name}",
                        platform, sysroot, sdk_name, archs, deployment_target)

    manifest = {
        "schema_version": 1,
        "engine_family": "evo",
        "kind": kind,
        "platform": platform,
        "sdk": sdk_name,
        "archs": archs,
        "lipo_info": lipo_info,
        "deployment_target": deployment_target,
        "sources_lock_sha256": sha256_file(DEFAULT_LOCK if args.lock is None else Path(args.lock)),
        "sources": {k: {"repository": v["repository"], "commit": v["commit"]}
                    for k, v in lock["sources"].items() if k != "scheme"},
        "dependencies": {k: v["commit"] for k, v in lock["dependencies"].items()},
        "lua_jit_enabled": False,
        "link_probe": {"mode": "all_load", "outputs": [Path(p).name for p in probes]},
        "lua_patch_sha256": patch_info,
        "files": {
            "lib/libWanxiangRime.a": {"sha256": sha256_file(merged_a), "size": merged_a.stat().st_size},
            "include/rime_api.h": {"sha256": sha256_file(output / "include/rime_api.h")},
        },
    }
    (output / "sdk-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"Built {kind} EVO static SDK ({lipo_info}) -> {output}")
    return manifest


def create_ios_xcframework(device_sdk, sim_sdk, output_xcframework):
    device_sdk, sim_sdk, output_xcframework = map(Path, (device_sdk, sim_sdk, output_xcframework))
    if output_xcframework.exists():
        shutil.rmtree(output_xcframework)
    output_xcframework.parent.mkdir(parents=True, exist_ok=True)
    run([
        "xcodebuild", "-create-xcframework",
        "-library", device_sdk / "lib/libWanxiangRime.a",
        "-headers", device_sdk / "include",
        "-library", sim_sdk / "lib/libWanxiangRime.a",
        "-headers", sim_sdk / "include",
        "-output", output_xcframework,
    ])
    if not (output_xcframework / "Info.plist").is_file():
        raise RuntimeError("XCFramework Info.plist missing after create-xcframework")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", choices=["macos", "ios-device", "ios-sim"])
    parser.add_argument("--output", type=Path)
    parser.add_argument("--work-dir", type=Path)
    parser.add_argument("--archs", help="Semicolon-separated architectures (macos: arm64;x86_64; ios: arm64)")
    parser.add_argument("--deployment-target")
    parser.add_argument("--lock", type=Path, default=DEFAULT_LOCK)
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--make-xcframework", nargs=2, metavar=("DEVICE_SDK", "SIM_SDK"))
    parser.add_argument("--xcframework-output", type=Path)
    args = parser.parse_args()

    if args.make_xcframework:
        if not args.xcframework_output:
            parser.error("--make-xcframework requires --xcframework-output")
        create_ios_xcframework(args.make_xcframework[0], args.make_xcframework[1],
                               args.xcframework_output)
        return
    if not args.kind or not args.output:
        parser.error("--kind and --output are required for SDK builds")
    if not args.archs:
        args.archs = {"macos": "arm64;x86_64", "ios-device": "arm64", "ios-sim": "arm64;x86_64"}[args.kind]
    lock = load_lock(args.lock)
    build_slice(args.kind, args, lock)


if __name__ == "__main__":
    main()
