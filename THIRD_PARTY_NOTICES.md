# Third-Party Notices and License Review

BS Display Code's own source code is licensed under the [Apache License, Version 2.0](LICENSE).
Third-party components retain their respective licenses and copyright notices.

The machine-readable inventory in [`THIRD_PARTY_INVENTORY.json`](THIRD_PARTY_INVENTORY.json) is checked by `python3 Scripts/check-licenses.py`.

## Dependency policy

1. Prefer permissive licenses (Apache-2.0, MIT, BSD-2-Clause, BSD-3-Clause, ISC).
2. Review any exception individually before adding it to `THIRD_PARTY_INVENTORY.json`.
3. Record exact version, source URL, integrity checksum, direct/transitive status, and separate reviews for source distribution and App Store distribution.
4. Keep third-party license texts bundled in the application resources.
5. Never bundle Apple SDK headers, `.swiftinterface` files, or third-party repository contents without separate redistribution rights.

## Bundled and linked components

| Component | Version | Kind | License | Source distribution | App Store distribution |
| --- | --- | --- | --- | --- | --- |
| `libgit2` | `1.9.7` | Direct (C) | GPL-2.0 with Linking Exception (`GPL-2.0-only WITH GCC-exception-2.0`) | Approved exception | Approved exception |
| `cmark-gfm` | `0.29.0.gfm.14` | Direct (C) | BSD-2-Clause (with portions under permissive notices) | Approved | Approved |
| `mermaid` | `13.0.0` | Direct (npm, one script) | MIT (its notices for bundled code ship with it) | Approved | Approved |
| `ICSharpCode.Decompiler` | `11.2.0.10050` | Direct (NuGet) | MIT | Approved | Approved |
| `Microsoft.CodeAnalysis.CSharp` | `5.3.0` | Direct (NuGet) | MIT | Approved | Approved |
| `Microsoft.CodeAnalysis.Common` | `5.3.0` | Transitive (NuGet) | MIT | Approved | Approved |
| `Microsoft.CodeAnalysis.Analyzers` | `5.3.0-2.25625.1` | Transitive (NuGet) | MIT | Approved | Approved |
| `NuGet.Frameworks` | `7.0.1` | Direct (NuGet) | Apache-2.0 | Approved | Approved |
| `NuGet.Versioning` | `7.0.1` | Direct (NuGet) | Apache-2.0 | Approved | Approved |
| `Microsoft.DotNet.ILCompiler` | `10.0.15` | Auto-referenced (NuGet) | MIT | Approved | Approved |
| `Microsoft.NET.ILLink.Tasks` | `10.0.15` | Auto-referenced (NuGet) | MIT | Approved | Approved |
| `Microsoft.NETCore.App.Ref` | `10.0.x` | Bundled reference pack | MIT | Not committed | Approved |
| `Microsoft.AspNetCore.App.Ref` | `10.0.15` | Bundled reference pack | MIT | Not committed | Approved |

## Downloaded, never bundled

The app fetches these into an on-device cache when someone follows a name into them or asks for them. They are not committed to this repository and not copied into the app bundle. The header of each file names the library and version, and for Swift, Python, Rust, Go and Elixir also the license.

| Component | Version | License | Source distribution | App Store distribution |
| --- | --- | --- | --- | --- |
| CPython standard library source (`3.8`–`3.15` series) | pinned per series in `PythonSourcePins.swift` | PSF-2.0 | Approved exception | Approved exception |
| typeshed standard library stubs | pinned commit in `PythonSourcePins.swift` | Apache-2.0 | Approved | Approved |
| Swift standard library, concurrency and swift-foundation source | release tag in `SwiftSourceCatalog.swift` | Apache-2.0 | Not redistributed | Not redistributed |
| Java library source archives from Maven Central | the exact release a project declares | as the library declares, not shown in the app | Not redistributed | Not redistributed |
| Python dependencies pinned by a project | the exact release the project pins | as the package declares | Not redistributed | Not redistributed |
| Rust standard library source | the release a project states | MIT OR Apache-2.0 | Not redistributed | Not redistributed |
| Rust crates from crates.io | the exact version a project fixes | as the crate declares | Not redistributed | Not redistributed |
| Go standard library source | the release a project states | BSD-3-Clause | Not redistributed | Not redistributed |
| Go modules from Go's module proxy | the exact version a project fixes | as the module's license file says | Not redistributed | Not redistributed |
| Elixir standard library source | the release a project states | Apache-2.0 | Not redistributed | Not redistributed |
| Elixir packages from Hex | the exact version a project fixes | as the package declares | Not redistributed | Not redistributed |

A Python dependency is downloaded from PyPI only at a version a lock file or an `==` pin names, is checked against the SHA-256 PyPI publishes, and only its Python files are unpacked. Its declared license is shown in the file header. Downloaded code is never executed.

A Rust crate is downloaded only at the version a `Cargo.lock` or an `=` requirement names, and checked against the SHA-256 in the lock file or the crates.io index. A Go module is downloaded only at the version `go.mod` names, and checked against `go.sum` or Go's public checksum database. A Hex package is downloaded only at the version a `mix.lock` or an exact requirement names, and checked against the checksum in the lock file or the one Hex states. The standard libraries come from their publishers and are checked against the checksums published with each release. Only source files are unpacked.

## Exception note: PSF-2.0

The Python Software Foundation License 2.0 is permissive, but it requires its notice to remain with the code. CPython source is therefore only ever shown with its license named in the file header, and it is not redistributed.

## Exception note: `libgit2`

`libgit2` 1.9.7 is licensed under GPLv2 with an explicit linking exception in its upstream `COPYING` file permitting linking into combinations with other programs and distributing those combinations without imposing GPL restrictions on the host application. Any modifications to `libgit2` itself remain subject to GPLv2. Its `COPYING` file is copied into the app bundle as `libgit2-license.txt`.

## Excluded materials

- **Apple SDK contents** (headers, `.swiftinterface` files, symbol graphs, documentation): never copied into this repository or redistributed inside the app bundle. Development-machine access does not confer redistribution rights.
- **Unlicensed or copyleft third-party grammars / framework definitions**: must not be bundled without explicit individual review.
