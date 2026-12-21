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

## Exception note: `libgit2`

`libgit2` 1.9.7 is licensed under GPLv2 with an explicit linking exception in its upstream `COPYING` file permitting linking into combinations with other programs and distributing those combinations without imposing GPL restrictions on the host application. Any modifications to `libgit2` itself remain subject to GPLv2. Its `COPYING` file is copied into the app bundle as `libgit2-license.txt`.

## Excluded materials

- **Apple SDK contents** (headers, `.swiftinterface` files, symbol graphs, documentation): never copied into this repository or redistributed inside the app bundle. Development-machine access does not confer redistribution rights.
- **Unlicensed or copyleft third-party grammars / framework definitions**: must not be bundled without explicit individual review.
