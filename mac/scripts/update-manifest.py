#!/usr/bin/env python3
"""latest.json for SoundQuar updates (one file for macOS and Windows, Tauri's updater format).

The same script lives in soundcloud-mac/scripts and soundquar-win/scripts. Python 3 standard library only.

  update-manifest.py set-platform --manifest latest.json --version 0.9.1 --notes-file notes.md \
      --platform darwin-aarch64 --url URL --signature SIG [--sha256 HEX --size N]
      Creates the manifest or adds/replaces one platform. Refuses a manifest of another version.
  update-manifest.py check --manifest latest.json [--require darwin-aarch64,windows-x86_64] [--allow-test-urls]
      Checks the file the apps will read; prints a summary. Exit 1 on any problem.
"""
import argparse
import base64
import datetime
import json
import os
import re
import sys
import tempfile

REPO_PREFIX = "https://github.com/playciber14-maker/soundquar/releases/download/"
PLATFORMS = ("darwin-aarch64", "windows-x86_64")
VERSION_RE = re.compile(r"^\d{1,6}\.\d{1,6}\.\d{1,6}$")


def fail(msg):
    print("update-manifest: " + msg, file=sys.stderr)
    sys.exit(1)


def load(path):
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as f:
        try:
            return json.load(f)
        except json.JSONDecodeError as e:
            fail(f"{path} is not valid JSON: {e}")


def save(path, data):
    folder = os.path.dirname(os.path.abspath(path))
    os.makedirs(folder, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".latest-", suffix=".json")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(tmp, path)


def signed_version(sig_text):
    """The version a minisign signature was made for: the "version:" field of its trusted comment (as Tauri reads it)."""
    for line in sig_text.splitlines():
        if line.startswith("trusted comment:"):
            for field in line[len("trusted comment:"):].strip().split("\t"):
                if field.startswith("version:"):
                    return field[len("version:"):]
    return None


def problems(m, require=(), allow_test_urls=False):
    """Everything wrong with a manifest, as a list of texts (empty: fine)."""
    out = []
    if not isinstance(m, dict):
        return ["not a JSON object"]
    v = m.get("version")
    if not isinstance(v, str) or not VERSION_RE.match(v):
        out.append(f"version must be X.Y.Z numbers, got {v!r}")
    if not isinstance(m.get("notes", ""), str):
        out.append("notes must be text")
    plats = m.get("platforms")
    if not isinstance(plats, dict) or not plats:
        return out + ["no platforms"]
    for p in require:
        if p not in plats:
            out.append(f"platform {p} missing")
    for name, e in plats.items():
        if name not in PLATFORMS:
            out.append(f"unknown platform {name}")
            continue
        if not isinstance(e, dict):
            out.append(f"{name}: not an object")
            continue
        url = e.get("url")
        if not isinstance(url, str):
            out.append(f"{name}: no url")
        elif not (allow_test_urls and url.startswith("http://127.0.0.1")):
            tag = f"{REPO_PREFIX}v{v}/"
            if not url.startswith(tag):
                out.append(f"{name}: url must start with {tag}")
        sig = e.get("signature")
        if not isinstance(sig, str) or not sig:
            out.append(f"{name}: no signature")
            continue
        try:
            raw = base64.b64decode(sig, validate=True)
        except Exception:
            out.append(f"{name}: signature is not base64")
            continue
        if name == "darwin-aarch64":
            if len(raw) != 64:
                out.append(f"{name}: signature must be 64 bytes (Ed25519)")
            sha = e.get("sha256")
            if not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{64}", sha):
                out.append(f"{name}: sha256 must be 64 lowercase hex digits")
            size = e.get("size")
            if not isinstance(size, int) or isinstance(size, bool) or size <= 0:
                out.append(f"{name}: size must be a positive whole number")
        else:
            text = raw.decode("utf-8", "replace")
            if "trusted comment:" not in text:
                out.append(f"{name}: signature is not a minisign signature")
            elif isinstance(v, str) and signed_version(text) != v:
                out.append(f"{name}: signature is not bound to version {v} (sign with --app-version)")
    return out


def cmd_set(a):
    if not VERSION_RE.match(a.version):
        fail(f"version must be X.Y.Z numbers, got {a.version!r}")
    m = load(a.manifest)
    if m is None:
        m = {"version": a.version, "notes": "", "pub_date": "", "platforms": {}}
    elif m.get("version") != a.version:
        fail(f"{a.manifest} is for version {m.get('version')!r}, not {a.version}: use a new file for a new version")
    if a.notes_file:
        with open(a.notes_file, encoding="utf-8") as f:
            m["notes"] = f.read().strip()
    m["pub_date"] = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    entry = {"url": a.url, "signature": a.signature}
    if a.platform == "darwin-aarch64":
        if a.sha256 is None or a.size is None:
            fail("darwin-aarch64 needs --sha256 and --size")
        entry["sha256"] = a.sha256.lower()
        entry["size"] = a.size
    m.setdefault("platforms", {})[a.platform] = entry
    found = problems(m, allow_test_urls=a.allow_test_urls)
    if found:
        fail("; ".join(found))
    save(a.manifest, m)
    print(f"{a.manifest}: {a.platform} {a.version} written")


def cmd_check(a):
    m = load(a.manifest)
    if m is None:
        fail(f"{a.manifest} does not exist")
    req = [p for p in (a.require or "").split(",") if p]
    found = problems(m, req, a.allow_test_urls)
    if found:
        fail("; ".join(found))
    print(f"{a.manifest}: version {m['version']}, platforms: {', '.join(sorted(m['platforms']))} - OK")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("set-platform")
    s.add_argument("--manifest", required=True)
    s.add_argument("--version", required=True)
    s.add_argument("--notes-file")
    s.add_argument("--platform", required=True, choices=PLATFORMS)
    s.add_argument("--url", required=True)
    s.add_argument("--signature", required=True)
    s.add_argument("--sha256")
    s.add_argument("--size", type=int)
    s.add_argument("--allow-test-urls", action="store_true", help=argparse.SUPPRESS)
    c = sub.add_parser("check")
    c.add_argument("--manifest", required=True)
    c.add_argument("--require")
    c.add_argument("--allow-test-urls", action="store_true", help=argparse.SUPPRESS)
    a = ap.parse_args(argv)
    {"set-platform": cmd_set, "check": cmd_check}[a.cmd](a)


if __name__ == "__main__":
    main()
