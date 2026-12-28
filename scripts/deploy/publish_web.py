#!/usr/bin/env python3
"""Publish an immutable Web export and switch the site to that release."""

import argparse
import hashlib
import json
import mimetypes
from pathlib import Path
from pathlib import PurePosixPath
import re
import subprocess
import tempfile
from urllib.parse import urlsplit


def aws(*args):
    try:
        result = subprocess.run(["aws", *args], capture_output=True, text=True)
    except FileNotFoundError:
        raise SystemExit("AWS CLI is required to publish a release.") from None
    if result.returncode:
        raise SystemExit(result.stderr.strip() or "AWS CLI command failed.")
    return result.stdout


def content_type(path):
    types = {
        ".wasm": "application/wasm",
        ".pck": "application/octet-stream",
        ".js": "text/javascript",
        ".html": "text/html",
    }
    return types.get(path.suffix.lower()) or mimetypes.guess_type(path)[0] or "application/octet-stream"


def verify_release(bucket, prefix, required):
    with tempfile.TemporaryDirectory() as temporary:
        manifest_path = Path(temporary) / "manifest.json"
        aws("s3api", "get-object", "--bucket", bucket, "--key", prefix + "release-manifest.json", str(manifest_path))
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(manifest, dict) or not all(name in manifest for name in required):
        raise SystemExit("Release manifest is incomplete.")
    for name, entry in manifest.items():
        path = PurePosixPath(name)
        if path.is_absolute() or ".." in path.parts or not isinstance(entry, dict):
            raise SystemExit("Release manifest contains an invalid entry.")
        info = json.loads(aws(
            "s3api", "head-object", "--bucket", bucket, "--key", prefix + name,
            "--query", "{Size:ContentLength,Sha256:Metadata.sha256}", "--output", "json",
        ))
        if info.get("Size") != entry.get("size") or info.get("Sha256") != entry.get("sha256"):
            raise SystemExit(f"Release object does not match its manifest: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--release", required=True, help="Unique release ID, such as a Git commit SHA")
    parser.add_argument("--game-url", required=True, help="Public WSS game URL")
    parser.add_argument("--directory", default="Web Export")
    parser.add_argument("--activate-only", action="store_true", help="Switch to an existing release")
    args = parser.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", args.release):
        parser.error("release must contain 1–80 letters, digits, underscores or hyphens")
    endpoint = urlsplit(args.game_url)
    if endpoint.scheme != "wss" or not endpoint.hostname or endpoint.username or endpoint.password or endpoint.fragment:
        parser.error("game URL must be a wss:// URL without credentials or a fragment")

    prefix = f"releases/{args.release}/"
    required = ("index.html", "index.js", "index.wasm", "index.pck")
    if args.activate_only:
        verify_release(args.bucket, prefix, required)
    else:
        directory = Path(args.directory)
        if not all((directory / name).is_file() for name in required):
            parser.error("directory must contain index.html, index.js, index.wasm and index.pck")
        existing = json.loads(aws(
            "s3api", "list-objects-v2", "--bucket", args.bucket,
            "--prefix", prefix, "--max-items", "1", "--output", "json",
        ))
        if existing.get("Contents"):
            parser.error("release already exists; choose a new ID or use --activate-only")
        manifest = {}
        for path in sorted(directory.rglob("*")):
            if not path.is_file():
                continue
            name = path.relative_to(directory).as_posix()
            if name == "release-manifest.json":
                parser.error("export directory contains the reserved release-manifest.json name")
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            manifest[name] = {"size": path.stat().st_size, "sha256": digest}
            aws(
                "s3", "cp", str(path), f"s3://{args.bucket}/{prefix + name}",
                "--content-type", content_type(path),
                "--cache-control", "public,max-age=31536000,immutable",
                "--metadata", f"sha256={digest}", "--only-show-errors",
            )
        # A release becomes eligible for activation only after every asset uploads.
        with tempfile.TemporaryDirectory() as temporary:
            manifest_path = Path(temporary) / "release-manifest.json"
            manifest_path.write_text(json.dumps(manifest, sort_keys=True), encoding="utf-8")
            aws(
                "s3", "cp", str(manifest_path), f"s3://{args.bucket}/{prefix}release-manifest.json",
                "--content-type", "application/json", "--cache-control", "no-store", "--only-show-errors",
            )

    game_url = json.dumps(args.game_url).replace("<", "\\u003c")
    launcher = f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><title>MP Hot Rum</title>
<p><a href="/{prefix}index.html">Open MP Hot Rum</a></p>
<script>
const target = new URL("/{prefix}index.html", location.origin);
const query = new URLSearchParams(location.search);
if (!query.has("server_url")) query.set("server_url", {game_url});
target.search = query.toString();
target.hash = location.hash;
location.replace(target);
</script></html>
"""
    with tempfile.TemporaryDirectory() as temporary:
        index = Path(temporary) / "index.html"
        index.write_text(launcher, encoding="utf-8")
        aws(
            "s3", "cp", str(index), f"s3://{args.bucket}/index.html",
            "--content-type", "text/html", "--cache-control", "no-store", "--only-show-errors",
        )
    print(f"Activated release {args.release}")


if __name__ == "__main__":
    main()
