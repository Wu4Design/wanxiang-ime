#!/usr/bin/env python3
"""Stage the EVO Wanxiang scheme for Apple app bundles with upstream validation."""
import argparse
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import shutil
import tempfile
import zipfile

from build_evo_sdk import DEFAULT_LOCK, load_lock, safe_extract_tar, download

REPO_ROOT = Path(__file__).resolve().parents[3]


def load_upstream_scheme_tool():
    script = REPO_ROOT / "shared/tools/bundle-wanxiang-scheme.py"
    spec = importlib.util.spec_from_file_location("wanxiang_bundle_tool", script)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def validate_staged_files(file_map):
    """Run upstream zip validation on an in-memory {name: bytes} mapping."""
    tool = load_upstream_scheme_tool()
    missing = tool.REQUIRED - set(file_map)
    if missing:
        raise ValueError("Scheme missing required files: " + ", ".join(sorted(missing)))
    for name in file_map:
        if not tool.allowed(name):
            raise ValueError(f"Unexpected scheme file: {name}")
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name in sorted(file_map):
            archive.writestr(name, file_map[name])
    buf.seek(0)
    with zipfile.ZipFile(buf) as archive:
        count = tool.validate_zip(archive)
        digests = tool.file_digests(archive)
    return count, digests


def stage_from_file_map(file_map, output_dir, provenance):
    count, digests = validate_staged_files(file_map)
    output_dir = Path(output_dir)
    rime_data = output_dir / "rime-data"
    if rime_data.exists():
        shutil.rmtree(rime_data)
    rime_data.mkdir(parents=True)
    for name, data in sorted(file_map.items()):
        target = rime_data / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
    manifest = {
        "schema_version": 1,
        **provenance,
        "files": count,
        "uncompressed_bytes": sum(len(v) for v in file_map.values()),
        "file_hashes": digests,
    }
    (output_dir / "rime-scheme-manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def stage_from_tarball(archive, output_dir, lock):
    scheme_lock = lock["sources"]["scheme"]
    actual_sha = hashlib.sha256(Path(archive).read_bytes()).hexdigest()
    if actual_sha != scheme_lock["sha256_tarball"]:
        raise ValueError(f"Scheme tarball SHA256 mismatch: {actual_sha}")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        safe_extract_tar(archive, root)
        roots = [p for p in root.iterdir() if p.is_dir()]
        if len(roots) != 1:
            raise ValueError("Unexpected scheme archive top-level layout")
        src_root = roots[0]
        file_map = {}
        for path in sorted(src_root.rglob("*")):
            if not path.is_file() or path.is_symlink():
                continue
            rel = path.relative_to(src_root).as_posix()
            # Reuse upstream allowed() before reading any unexpected bytes.
            if load_upstream_scheme_tool().allowed(rel):
                file_map[rel] = path.read_bytes()
        return stage_from_file_map(file_map, output_dir, {
            "repository": scheme_lock["repository"],
            "branch": scheme_lock.get("branch"),
            "commit": scheme_lock["commit"],
            "source_tarball_sha256": actual_sha,
        })


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--archive", type=Path, help="Local verified scheme tarball (offline use)")
    parser.add_argument("--cache-dir", type=Path, help="Download cache directory")
    parser.add_argument("--lock", type=Path, default=DEFAULT_LOCK)
    args = parser.parse_args()

    lock = load_lock(args.lock)
    archive = args.archive
    if archive is None:
        scheme = lock["sources"]["scheme"]
        cache = args.cache_dir or (Path.cwd() / ".cache/wanxiang-apple")
        repo = scheme["repository"]
        commit = scheme["commit"]
        archive = Path(cache) / "_downloads" / f"{repo.replace('/', '_')}-{commit}.tar.gz"
        download([
            f"https://codeload.github.com/{repo}/tar.gz/{commit}",
            f"https://ghproxy.net/https://github.com/{repo}/archive/{commit}.tar.gz",
        ], archive, scheme["sha256_tarball"])
    manifest = stage_from_tarball(archive, args.output, lock)
    print(f"Staged {manifest['files']} scheme files ({manifest['commit'][:12]}) -> {args.output / 'rime-data'}")


if __name__ == "__main__":
    main()
