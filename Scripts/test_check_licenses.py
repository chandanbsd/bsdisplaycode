#!/usr/bin/env python3
"""Unit tests for Scripts/check-licenses.py."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).resolve().parent / "check-licenses.py"
SPEC = importlib.util.spec_from_file_location("check_licenses", MODULE_PATH)
assert SPEC and SPEC.loader
check_licenses = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(check_licenses)


def _create_fixture(root: Path, inventory: dict) -> None:
    (root / "LICENSE").write_text("Apache License\nVersion 2.0, January 2004\n", encoding="utf-8")
    (root / "NOTICE").write_text("BS Display Code\nApache License, Version 2.0\n", encoding="utf-8")
    (root / "THIRD_PARTY_NOTICES.md").write_text("# Notices\n", encoding="utf-8")
    (root / "THIRD_PARTY_INVENTORY.json").write_text(json.dumps(inventory), encoding="utf-8")
    scripts = root / "Scripts"
    scripts.mkdir(parents=True, exist_ok=True)
    (scripts / "build-native.sh").write_text(
        'git_version=1.9.7\n'
        'markdown_version=0.29.0.gfm.14\n'
        'source_archive libgit2 "$git_version" "https://example.invalid/libgit2.tar.gz" \\\n'
        '    ' + ("a" * 64) + '\n',
        encoding="utf-8",
    )
    semantics = root / "Native" / "Semantics"
    semantics.mkdir(parents=True, exist_ok=True)
    (semantics / "ReaderSemantics.csproj").write_text(
        '<Project><ItemGroup><PackageReference Include="Example.Pkg" Version="1.2.3" /></ItemGroup></Project>',
        encoding="utf-8",
    )


def _base_inventory() -> dict:
    return {
        "projectLicense": "Apache-2.0",
        "components": [
            {
                "name": "libgit2",
                "ecosystem": "native-c",
                "version": "1.9.7",
                "dependencyKind": "direct",
                "license": "GPL-2.0-only WITH GCC-exception-2.0",
                "sourceUrl": "https://example.invalid/libgit2",
                "integrity": {"algorithm": "sha256", "value": "a" * 64},
                "manifest": "Scripts/build-native.sh",
                "distributionReview": {
                    "sourceDistribution": "approved-exception",
                    "appStoreDistribution": "approved-exception",
                },
            },
            {
                "name": "Example.Pkg",
                "ecosystem": "nuget",
                "version": "1.2.3",
                "dependencyKind": "direct",
                "license": "MIT",
                "sourceUrl": "https://example.invalid/example",
                "integrity": {"algorithm": "sha512-base64", "value": "abc="},
                "manifest": "Native/Semantics/ReaderSemantics.csproj",
                "distributionReview": {
                    "sourceDistribution": "approved",
                    "appStoreDistribution": "approved",
                },
            },
        ],
    }


class LicenseCheckTests(unittest.TestCase):
    def test_valid_fixture_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _create_fixture(root, _base_inventory())
            self.assertEqual(check_licenses.check_repository(root), [])

    def test_unreviewed_copyleft_license_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            inv = _base_inventory()
            inv["components"][1]["license"] = "GPL-3.0-only"
            _create_fixture(root, inv)
            errors = check_licenses.check_repository(root)
            self.assertTrue(any("GPL-3.0-only" in err for err in errors))

    def test_missing_nuget_package_in_inventory_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            inv = _base_inventory()
            inv["components"].pop()
            _create_fixture(root, inv)
            errors = check_licenses.check_repository(root)
            self.assertTrue(any("Example.Pkg" in err for err in errors))

    def test_checksum_drift_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            inv = _base_inventory()
            inv["components"][0]["integrity"]["value"] = "b" * 64
            _create_fixture(root, inv)
            errors = check_licenses.check_repository(root)
            self.assertTrue(any("sha256 does not match" in err for err in errors))

    def _python_fixture(self, root: Path, commit: str, inventory_commit: str, license_id: str = "PSF-2.0") -> list:
        pins = root / "Packages/ReaderIntelligence/Sources/ReaderIntelligence"
        pins.mkdir(parents=True, exist_ok=True)
        (pins / "PythonSourcePins.swift").write_text(
            'CPythonRelease(minor: "3.11", tag: "v3.11.18", commit: "%s")\n'
            'static let typeshedCommit = "%s"\n' % (commit, "c" * 40),
            encoding="utf-8",
        )
        inv = _base_inventory()
        review = {"sourceDistribution": "approved-exception", "appStoreDistribution": "approved-exception"}
        inv["components"] += [
            {
                "name": "CPython 3.11 standard library source", "ecosystem": "python-source-download",
                "version": "3.11.18", "dependencyKind": "downloaded-source", "license": license_id,
                "sourceUrl": "https://example.invalid/cpython",
                "integrity": {"algorithm": "git-commit", "value": inventory_commit},
                "manifest": "x", "distributionReview": review,
            },
            {
                "name": "typeshed standard library stubs", "ecosystem": "python-source-download",
                "version": "ccccccc", "dependencyKind": "downloaded-source", "license": "Apache-2.0",
                "sourceUrl": "https://example.invalid/typeshed",
                "integrity": {"algorithm": "git-commit", "value": "c" * 40},
                "manifest": "x",
                "distributionReview": {"sourceDistribution": "approved", "appStoreDistribution": "approved"},
            },
        ]
        _create_fixture(root, inv)
        return check_licenses.check_repository(root)

    def test_reviewed_psf_license_and_matching_pins_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(self._python_fixture(Path(tmp), "a" * 40, "a" * 40), [])

    def test_python_pin_drift_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            errors = self._python_fixture(Path(tmp), "a" * 40, "b" * 40)
            self.assertTrue(any("inventory commit does not match" in err for err in errors))

    def test_psf_license_needs_the_exception_review(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            errors = self._python_fixture(root, "a" * 40, "a" * 40)
            self.assertEqual(errors, [])
            inv = json.loads((root / "THIRD_PARTY_INVENTORY.json").read_text(encoding="utf-8"))
            for entry in inv["components"]:
                if entry["name"].startswith("CPython"):
                    entry["distributionReview"] = {"sourceDistribution": "approved", "appStoreDistribution": "approved"}
            (root / "THIRD_PARTY_INVENTORY.json").write_text(json.dumps(inv), encoding="utf-8")
            self.assertTrue(any("approved-exception" in err for err in check_licenses.check_repository(root)))

    def test_malformed_git_commit_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            errors = self._python_fixture(Path(tmp), "a" * 40, "xyz")
            self.assertTrue(any("invalid git commit" in err for err in errors))

    def test_missing_python_pin_in_inventory_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self._python_fixture(root, "a" * 40, "a" * 40)
            inv = json.loads((root / "THIRD_PARTY_INVENTORY.json").read_text(encoding="utf-8"))
            inv["components"] = [c for c in inv["components"] if not c["name"].startswith("CPython")]
            (root / "THIRD_PARTY_INVENTORY.json").write_text(json.dumps(inv), encoding="utf-8")
            self.assertTrue(any("missing from inventory" in err for err in check_licenses.check_repository(root)))

    def test_actual_repository_passes(self) -> None:
        repo = Path(__file__).resolve().parent.parent
        self.assertEqual(check_licenses.check_repository(repo), [])


if __name__ == "__main__":
    unittest.main()
