# 00004 Navigation across projects and packages
date: 2026-12-10

Go to Definition follows a C# reference wherever it leads: another project in the workspace, .NET, ASP.NET Core, or a NuGet package. The app stays a read-only code reader.

Today the jump works between a project and the projects it references directly. It fails for a project referenced through another project, for a project reference whose letter case differs from the folders on disk, for ASP.NET Core types, and for any definition whose source is outside the workspace.

## End state

```mermaid
flowchart LR
    Open["Clone, open, pull,<br/>or switch branch"] --> Read["Read the workspace right away"]
    Open --> Download["Packages download<br/>in the background"]
    Download --> Saved["Kept for offline reading"]
```

```mermaid
flowchart TB
    Tap["Tap a C# reference"] --> Where{"Declared in the workspace?"}
    Where -->|Yes| File["Open that file"]
    Where -->|"No: .NET, ASP.NET Core, or a package"| Original{"Original source available?"}
    Original -->|Yes| Source["Show original source"]
    Original -->|No| Decompile{"Can it be decompiled?"}
    Decompile -->|Yes| Decompiled["Show decompiled code"]
    Decompile -->|No| Signatures["Show signatures"]
```

### Between projects

- [ ] Go to Definition reaches any project that the current project references, directly or through other projects.
- [ ] A project reference resolves when its letter case differs from the folders on disk.
- [ ] ASP.NET Core references resolve, in web projects and in class libraries that use ASP.NET Core, including names the project imports implicitly.

### Packages

- [ ] After a clone, open, pull, or branch switch, everything the projects need from outside the workspace downloads without being asked for: referenced NuGet packages, their dependencies, and the .NET and ASP.NET Core code.
- [ ] The workspace stays readable during the download, and the reader can see that it is in progress.
- [ ] Downloads are kept across launches. Once they finish, jumps into them work offline.
- [ ] If something cannot be downloaded, the reader says what and why. Everything else keeps working.
- [ ] Packages come from nuget.org without signing in.

### Inside external code

- [ ] Go to Definition on a .NET, ASP.NET Core, or package type or member opens it at its declaration. Back returns to the call site.
- [ ] The reader shows original source when it is available, decompiled code when it is not, and signatures when neither is possible. When original source has not been fetched yet and the iPad is offline, it shows decompiled code.
- [ ] The reader says which of the three it is showing.
- [ ] References inside external code can be followed the same way.
- [ ] Split View treats a jump into external code like any other definition jump.

### Boundaries

- [ ] The app only reads what it downloads. It never runs it.

### Verification

- [ ] Verify through the running app in an iPad simulator, using a repository with an ASP.NET Core project, class libraries that reference each other indirectly, and a third-party package. Jump between projects and into .NET, ASP.NET Core, and the package. Repeat offline after the downloads finish.

## Arrival decisions

### D1. Show original source, then decompiled code, then signatures

Why: original source is what the author wrote, comments included. The two fallbacks let a jump land on something useful when it is not available.

Not taken: original source with signatures as the only fallback, because a package without published source would hide its implementation. Decompiled code only, because it loses comments and can differ in names and structure. Signatures only, because they do not show how anything works.

### D2. Download packages automatically

Why: saved repositories are meant to be readable offline, so packages should already be there.

Not taken: a **Restore Packages** button, because jumps into packages would fail until it is tapped. Downloading each package on the first jump into it, because an unvisited package would be missing offline.

### D3. Keep the app read-only

Why: the need is to read and navigate whole solutions.

Not taken: editing and creating projects, which is outside that need. Running code, which is also outside it and which Apple allows only with conditions.

### D4. Use public packages only

Why: it matches how the app clones repositories, anonymously over HTTPS.

Not taken: private package feeds, because they need sign-in and credential storage.

## Settles

None.
