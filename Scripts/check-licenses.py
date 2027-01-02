#!/usr/bin/env python3
"""Verify BS Display Code licensing files and third-party dependency inventory."""

from __future__ import annotations

import json
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Dict, List, Tuple

ALLOWED_PERMISSIVE_LICENSES = {
    "Apache-2.0",
    "MIT",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "Zlib",
}

APPROVED_EXCEPTION_LICENSES = {
    "GPL-2.0-only WITH GCC-exception-2.0",
    # Permissive, but its notice must travel with the code, so each use is reviewed individually.
    "PSF-2.0",
}

REQUIRED_INTEGRITY_ALGORITHMS = {"sha256", "sha512-base64", "sdk-pack", "git-commit"}

PYTHON_PINS_PATH = Path("Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourcePins.swift")


def parse_build_native_archives(path: Path) -> Dict[str, Tuple[str, str]]:
    """Extract (version, sha256) pairs declared in Scripts/build-native.sh."""
    text = path.read_text(encoding="utf-8")
    versions = {
        "libgit2": _match_group(text, r'git_version=([0-9A-Za-z.\-]+)'),
        "cmark-gfm": _match_group(text, r'markdown_version=([0-9A-Za-z.\-]+)'),
        "mermaid": _match_group(text, r'mermaid_version=([0-9A-Za-z.\-]+)'),
    }
    archives: Dict[str, Tuple[str, str]] = {}
    pattern = re.compile(
        r'source_archive\s+([A-Za-z0-9_\-]+)\s+\S+\s+"[^"]+"\s+\\?\s*\n\s*([0-9a-f]{64})'
    )
    for match in pattern.finditer(text):
        name, sha256 = match.group(1), match.group(2)
        if name in versions and versions[name]:
            archives[name] = (versions[name], sha256)
    return archives


def parse_csproj_packages(path: Path) -> Dict[str, str]:
    """Extract direct PackageReference (id -> version) from a .csproj file."""
    tree = ET.parse(path)
    root = tree.getroot()
    packages: Dict[str, str] = {}
    for elem in root.iter():
        tag = elem.tag.split("}")[-1]
        if tag == "PackageReference":
            name = elem.attrib.get("Include")
            version = elem.attrib.get("Version")
            if name and version:
                packages[name] = version
    return packages


def parse_python_pins(path: Path) -> Tuple[Dict[str, Tuple[str, str]], str]:
    """Extract the pinned CPython releases (minor -> (tag, commit)) and the typeshed commit."""
    text = path.read_text(encoding="utf-8")
    releases = {
        minor: (tag, commit)
        for minor, tag, commit in re.findall(
            r'CPythonRelease\(minor: "([0-9.]+)", tag: "(v[0-9.]+)", commit: "([0-9a-f]{40})"\)', text
        )
    }
    return releases, _match_group(text, r'typeshedCommit = "([0-9a-f]{40})"')


def _match_group(text: str, pattern: str) -> str:
    match = re.search(pattern, text)
    return match.group(1) if match else ""


def check_repository(repo: Path) -> List[str]:
    errors: List[str] = []

    license_file = repo / "LICENSE"
    if not license_file.is_file():
        errors.append("LICENSE is missing.")
    else:
        license_text = license_file.read_text(encoding="utf-8")
        if "Apache License" not in license_text or "Version 2.0, January 2004" not in license_text:
            errors.append("LICENSE does not contain the Apache License, Version 2.0 text.")

    notice_file = repo / "NOTICE"
    if not notice_file.is_file():
        errors.append("NOTICE is missing.")
    else:
        notice_text = notice_file.read_text(encoding="utf-8")
        if "BS Display Code" not in notice_text or "Apache License, Version 2.0" not in notice_text:
            errors.append("NOTICE must identify BS Display Code and reference Apache License, Version 2.0.")

    notices_md = repo / "THIRD_PARTY_NOTICES.md"
    if not notices_md.is_file():
        errors.append("THIRD_PARTY_NOTICES.md is missing.")

    inventory_path = repo / "THIRD_PARTY_INVENTORY.json"
    if not inventory_path.is_file():
        errors.append("THIRD_PARTY_INVENTORY.json is missing.")
        return errors

    try:
        inventory = json.loads(inventory_path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        errors.append(f"THIRD_PARTY_INVENTORY.json is invalid JSON: {exc}")
        return errors

    if inventory.get("projectLicense") != "Apache-2.0":
        errors.append(f"Expected projectLicense 'Apache-2.0', got {inventory.get('projectLicense')!r}.")

    components = inventory.get("components")
    if not isinstance(components, list) or not components:
        errors.append("THIRD_PARTY_INVENTORY.json must contain a non-empty 'components' list.")
        return errors

    by_name: Dict[str, dict] = {}
    for entry in components:
        name = entry.get("name")
        if not name:
            errors.append("Inventory entry is missing 'name'.")
            continue
        if name in by_name:
            errors.append(f"Duplicate inventory entry for '{name}'.")
        by_name[name] = entry

        for field in ("ecosystem", "version", "dependencyKind", "license", "sourceUrl", "manifest"):
            if not entry.get(field):
                errors.append(f"{name}: missing required field '{field}'.")

        manifest = entry.get("manifest")
        if manifest and not (repo / manifest).exists():
            errors.append(f"{name}: manifest {manifest!r} does not exist.")

        integrity = entry.get("integrity") or {}
        algo = integrity.get("algorithm")
        val = integrity.get("value")
        if algo not in REQUIRED_INTEGRITY_ALGORITHMS or not val:
            errors.append(f"{name}: integrity must specify a supported algorithm and non-empty value.")
        elif algo == "sha256" and not re.fullmatch(r"[0-9a-f]{64}", val):
            errors.append(f"{name}: invalid sha256 checksum {val!r}.")
        elif algo == "git-commit" and not re.fullmatch(r"[0-9a-f]{40}", val):
            errors.append(f"{name}: invalid git commit {val!r}.")

        license_id = entry.get("license", "")
        review = entry.get("distributionReview") or {}
        source_review = review.get("sourceDistribution")
        appstore_review = review.get("appStoreDistribution")
        if not source_review or not appstore_review:
            errors.append(f"{name}: distributionReview must record both sourceDistribution and appStoreDistribution.")

        if license_id in ALLOWED_PERMISSIVE_LICENSES:
            pass
        elif license_id in APPROVED_EXCEPTION_LICENSES:
            if source_review != "approved-exception" or appstore_review != "approved-exception":
                errors.append(f"{name}: exception license '{license_id}' must be recorded as 'approved-exception'.")
        else:
            errors.append(f"{name}: license '{license_id}' is not in the permissive or approved-exception lists.")

    build_native = repo / "Scripts" / "build-native.sh"
    if not build_native.is_file():
        errors.append("Scripts/build-native.sh is missing, so its versions cannot be checked.")
    else:
        archives = parse_build_native_archives(build_native)
        for name, (version, sha256) in archives.items():
            entry = by_name.get(name)
            if not entry:
                errors.append(f"Native archive '{name}' ({version}) in build-native.sh is missing from inventory.")
                continue
            if entry.get("version") != version:
                errors.append(f"{name}: inventory version {entry.get('version')!r} != build-native.sh {version!r}.")
            if (entry.get("integrity") or {}).get("value") != sha256:
                errors.append(f"{name}: inventory sha256 does not match build-native.sh.")

    pins_file = repo / PYTHON_PINS_PATH
    if not pins_file.is_file():
        errors.append(f"{PYTHON_PINS_PATH} is missing, so its versions cannot be checked.")
    else:
        releases, typeshed_commit = parse_python_pins(pins_file)
        for minor, (tag, commit) in releases.items():
            entry = by_name.get(f"CPython {minor} standard library source")
            if not entry:
                errors.append(f"CPython {minor} ({tag}) in PythonSourcePins.swift is missing from inventory.")
                continue
            if entry.get("version") != tag[1:]:
                errors.append(f"CPython {minor}: inventory version {entry.get('version')!r} != PythonSourcePins.swift {tag[1:]!r}.")
            if (entry.get("integrity") or {}).get("value") != commit:
                errors.append(f"CPython {minor}: inventory commit does not match PythonSourcePins.swift.")
        stubs = by_name.get("typeshed standard library stubs")
        if not stubs:
            errors.append("typeshed in PythonSourcePins.swift is missing from inventory.")
        elif (stubs.get("integrity") or {}).get("value") != typeshed_commit:
            errors.append("typeshed: inventory commit does not match PythonSourcePins.swift.")

    csproj = repo / "Native" / "Semantics" / "ReaderSemantics.csproj"
    if not csproj.is_file():
        errors.append("Native/Semantics/ReaderSemantics.csproj is missing, so its versions cannot be checked.")
    else:
        for name, version in parse_csproj_packages(csproj).items():
            entry = by_name.get(name)
            if not entry:
                errors.append(f"NuGet package '{name}' ({version}) in ReaderSemantics.csproj is missing from inventory.")
                continue
            if entry.get("version") != version:
                errors.append(f"{name}: inventory version {entry.get('version')!r} != ReaderSemantics.csproj {version!r}.")

    return errors


def main() -> int:
    repo = Path(__file__).resolve().parent.parent
    errors = check_repository(repo)
    if errors:
        for error in errors:
            print(f"license check error: {error}", file=sys.stderr)
        return 1
    print("license check: 0 errors")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
