# 00001 iPad code reader
date: 2026-12-06

The initial release, 0.0.1, focuses on C# as the app’s first programming language and supports Markdown for documentation. The product is a general code reader. Additional programming languages will follow after the C# reading and navigation experience is complete.

## End state

```mermaid
flowchart LR
    Files["Open a folder from Files"] --> Reader["Read C# or Markdown"]
    Clone["Clone from a public HTTPS URL"] --> Library["Saved repositories"]
    Library -->|"Open a repository"| Branch["Selected branch"]
    Branch --> Reader
    Branch -->|"Switch Branch"| Other["Choose another branch"]
    Other --> Branch
    Branch -->|"Pull"| Remote["Read the remote branch tip"]
    Remote --> Reader
```

```mermaid
flowchart LR
    Call["Tap a C# type or method reference"] --> Resolve["Resolve in the active project's context"]
    Resolve -->|"Source declaration is available"| Definition["Open its file at the declaration"]
    Definition -->|"Back"| Call
    Resolve -->|"Missing context or source"| Stay["Stay at the reference and explain why"]
```

- [ ] A native Swift and SwiftUI app targets iPadOS. A file sidebar and reading pane use standard iPad navigation and adapt to narrow windows. The reading experience supports VoiceOver, system appearance, text sizing, and text selection.
- [ ] Users can open a source folder through Files or clone a public repository using an HTTPS Git URL that allows anonymous access. Source is read-only in the app. The app displays and analyzes repository content as data, without executing it.
- [ ] The library retains multiple local clones across launches. Users can reopen a downloaded repository offline and remove its local copy from the library. The reader shows one repository and branch at a time, starting on the remote default branch for a new clone.
- [ ] The current branch is visible. **Switch Branch** opens the selected branch, including branches available from the remote. Already-downloaded branches can be opened offline. If the current file exists on the new branch, the reader keeps it open.
- [ ] **Pull** is a separate, user-initiated action for the currently selected branch. It mirrors the remote branch tip, including after a force-push, and reports the result. A failed update leaves the last successfully opened revision readable. The file list, open content, and C# definition index reflect the same branch and revision after a successful switch or pull.
- [ ] C# files display syntax highlighting and line numbers. Users can tap a type or method reference to open the declaration at its source line and use Back to return to the call site.
- [ ] C# definition lookup uses the active project's language settings and references to resolve overloaded methods and follow references between projects when the required context is available. For a call through an interface, Go to Definition opens the interface member it resolves to. If necessary project context or declaration source is unavailable, the reader stays at the call site and shows why the jump is unavailable.
- [ ] Markdown opens in a reader with **Source** and **Rendered** views. Source shows the original Markdown text. Rendered displays headings, lists, tables, links, and code blocks.
- [ ] Perform all 0.0.1 app testing through the running app in an iPad simulator. Open a folder from Files and clone a public repository with multiple branches and C# projects. Switch branches, pull a normal update and a rewritten branch tip, and reopen a saved clone offline. Verify overload and cross-project definition jumps, return navigation, and both Markdown views.

## Arrival decisions

### D1. Provide project-aware C# definition navigation

Project context lets the reader land on the selected overload and follow a reference into another project. Matching only explicitly named types would miss calls made through fields and parameters. Adding typed receivers without project-aware resolution would still leave overloads and cross-project references outside the v1 guarantee.

### D2. Mirror the selected remote branch when the user pulls

A clone exists for reading, so the current remote branch tip is the version the user expects to see after Pull. A fast-forward-only update with a separate confirmation after a force-push would interrupt that workflow.

### D3. Retain multiple offline clones

A repository library lets users move between projects and read downloaded source without repeating a clone. A single retained clone would replace the existing copy when the user opens another repository.

### D4. Launch with C# as the first programming language

Focusing on one programming language gives v1 room to deliver and verify syntax highlighting and project-aware definition navigation end to end. Future languages can reuse the same file browsing, repository, and reading experience. A multi-language launch would spread that work across several language integrations before the C# experience is complete.

### D5. Test 0.0.1 through the iPad Simulator

Driving the app through its UI verifies the workflows users will rely on in the first release and keeps the codebase focused on shipping them. The release uses simulator walkthroughs in place of unit tests, integration tests, and physical-device testing.

## Settles

None.
