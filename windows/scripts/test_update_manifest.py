#!/usr/bin/env python3
"""Tests of update-manifest.py (the same file in soundcloud-mac/scripts and soundquar-win/scripts).
    python3 scripts/test_update_manifest.py
"""
import base64
import contextlib
import importlib.util
import io
import json
import os
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("update_manifest", os.path.join(HERE, "update-manifest.py"))
um = importlib.util.module_from_spec(spec)
spec.loader.exec_module(um)

V = "0.9.1"
BASE = f"https://github.com/playciber14-maker/soundquar/releases/download/v{V}/"
MAC_SIG = base64.b64encode(bytes(64)).decode()
def win_sig(version):
    """A stand-in with the shape of a minisign signature from `tauri signer sign --app-version`."""
    return base64.b64encode(f"untrusted comment: x\nRUT...\ntrusted comment: timestamp:1\tfile:a.exe\tversion:{version}\nabc\n".encode()).decode()


WIN_SIG = win_sig(V)


def good():
    return {"version": V, "notes": "n", "pub_date": "", "platforms": {
        "darwin-aarch64": {"url": BASE + "a.zip", "signature": MAC_SIG, "sha256": "ab" * 32, "size": 10},
        "windows-x86_64": {"url": BASE + "a.exe", "signature": WIN_SIG}}}


def run(args):
    out, err = io.StringIO(), io.StringIO()
    code = 0
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        try:
            um.main(args)
        except SystemExit as e:
            code = e.code or 0
    return code, out.getvalue() + err.getvalue()


class Problems(unittest.TestCase):
    def test_good(self):
        self.assertEqual(um.problems(good(), ["darwin-aarch64", "windows-x86_64"]), [])

    def test_bad_cases(self):
        cases = {
            "version": lambda m: m.update(version="0.9.1-beta"),
            "no platforms": lambda m: m.update(platforms={}),
            "unknown platform": lambda m: m["platforms"].update(linux={"url": "x", "signature": "y"}),
            "url other release": lambda m: m["platforms"]["darwin-aarch64"].update(url=BASE.replace(V, "0.9.0") + "a.zip"),
            "url other host": lambda m: m["platforms"]["windows-x86_64"].update(url="https://evil/a.exe"),
            "no signature": lambda m: m["platforms"]["darwin-aarch64"].update(signature=""),
            "not base64": lambda m: m["platforms"]["darwin-aarch64"].update(signature="!!!"),
            "mac sig length": lambda m: m["platforms"]["darwin-aarch64"].update(signature=base64.b64encode(b"x" * 10).decode()),
            "sha": lambda m: m["platforms"]["darwin-aarch64"].update(sha256="AB" * 32),
            "size": lambda m: m["platforms"]["darwin-aarch64"].update(size=0),
            "size bool": lambda m: m["platforms"]["darwin-aarch64"].update(size=True),
            "win not minisign": lambda m: m["platforms"]["windows-x86_64"].update(signature=base64.b64encode(b"hello").decode()),
            "win other version": lambda m: m["platforms"]["windows-x86_64"].update(signature=win_sig("0.9.0")),
            "win longer version": lambda m: m["platforms"]["windows-x86_64"].update(signature=win_sig(V + "0")),
            "win no version": lambda m: m["platforms"]["windows-x86_64"].update(signature=base64.b64encode(b"untrusted comment: x\nRUT\ntrusted comment: timestamp:1\tfile:a.exe\nabc\n").decode()),
        }
        for name, change in cases.items():
            m = good()
            change(m)
            self.assertNotEqual(um.problems(m), [], name)

    def test_required_platform_missing(self):
        m = good()
        del m["platforms"]["windows-x86_64"]
        self.assertEqual(um.problems(m), [])
        self.assertNotEqual(um.problems(m, ["windows-x86_64"]), [])

    def test_test_urls_only_when_allowed(self):
        m = good()
        m["platforms"]["darwin-aarch64"]["url"] = "http://127.0.0.1:5/a.zip"
        self.assertNotEqual(um.problems(m), [])
        self.assertEqual(um.problems(m, allow_test_urls=True), [])


class Commands(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        self.m = os.path.join(self.d, "latest.json")
        self.notes = os.path.join(self.d, "notes.md")
        with open(self.notes, "w", encoding="utf-8") as f:
            f.write("Что нового\n")

    def set(self, platform, version=V, **kw):
        args = ["set-platform", "--manifest", self.m, "--version", version, "--notes-file", self.notes, "--platform", platform,
                "--url", BASE.replace(V, version) + ("a.zip" if platform.startswith("darwin") else "a.exe"),
                "--signature", MAC_SIG if platform.startswith("darwin") else win_sig(version)]
        if platform.startswith("darwin") and not kw.get("no_hash"):
            args += ["--sha256", "AB" * 32, "--size", "10"]
        return run(args)

    def test_merge_both_platforms(self):
        self.assertEqual(self.set("darwin-aarch64")[0], 0)
        self.assertEqual(self.set("windows-x86_64")[0], 0)
        m = json.load(open(self.m, encoding="utf-8"))
        self.assertEqual(sorted(m["platforms"]), ["darwin-aarch64", "windows-x86_64"])
        self.assertEqual(m["notes"], "Что нового")
        self.assertEqual(m["platforms"]["darwin-aarch64"]["sha256"], "ab" * 32)
        self.assertEqual(run(["check", "--manifest", self.m, "--require", "darwin-aarch64,windows-x86_64"])[0], 0)

    def test_refuses_other_version(self):
        self.assertEqual(self.set("darwin-aarch64")[0], 0)
        code, out = self.set("windows-x86_64", version="0.9.2")
        self.assertEqual(code, 1)
        self.assertIn("new file", out)
        self.assertEqual(json.load(open(self.m))["version"], V)

    def test_mac_needs_hash(self):
        self.assertEqual(self.set("darwin-aarch64", no_hash=True)[0], 1)
        self.assertFalse(os.path.exists(self.m))

    def test_check_missing_and_broken(self):
        self.assertEqual(run(["check", "--manifest", self.m])[0], 1)
        with open(self.m, "w") as f:
            f.write("{broken")
        self.assertEqual(run(["check", "--manifest", self.m])[0], 1)


if __name__ == "__main__":
    unittest.main()
