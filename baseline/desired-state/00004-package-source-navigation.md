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
    Original -->|No| Decompile{"May it be decompiled?<br/>See Decompiling"}
    Decompile -->|Yes| Decompiled["Show decompiled code"]
    Decompile -->|No| Signatures["Show signatures"]
```

```mermaid
flowchart TB
    Need["Original source is not available"] --> Setting{"Decompile external code<br/>is on in Settings?"}
    Setting -->|No| Signatures["Show signatures"]
    Setting -->|Yes| License{"Does the package declare<br/>an open-source license?"}
    License -->|No| Signatures
    License -->|Yes| Marked{"Is the assembly marked<br/>not to be decompiled?"}
    Marked -->|Yes| Signatures
    Marked -->|No| Waiver{"Has this repository<br/>accepted the waiver?"}
    Waiver -->|Declined| Signatures
    Waiver -->|Not asked yet| Ask["Ask, then follow the answer"]
    Waiver -->|Accepted| Decompiled["Show decompiled code"]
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

### Decompiling

- [ ] Decompiling is never done without the person's say-so. **Settings** has a switch, **Decompile external code**, which is on by default. When it is off, nothing is decompiled and the waiver is never shown.
- [ ] The first time a repository would need decompiled code, the reader asks for a waiver and waits. The waiver says that the person is responsible for having the license or permission to decompile the libraries the repository uses, and that the app disclaims responsibility for decompiling that breaks a license or a law.
- [ ] The answer is kept for that repository, whether the repository is cloned or opened from Files. Declining means signatures for that repository and no further asking. The answer can be changed later.
- [ ] A package is decompiled only when its manifest declares an open-source license, whatever the person accepted. A package with no license, a license file, or a license that is not open source is shown as signatures. When this applies, the waiver is not shown, because nothing would be decompiled.
- [ ] An assembly marked not to be decompiled is never decompiled.
- [ ] The reader says why it is showing signatures when the cause is one of the above.

### Boundaries

- [ ] The app only reads what it downloads. It never runs it.

### Verification

- [ ] Verify through the running app in an iPad simulator, using a repository with an ASP.NET Core project, class libraries that reference each other indirectly, and a third-party package. Jump between projects and into .NET, ASP.NET Core, and the package. Repeat offline after the downloads finish.
- [ ] Offline, confirm the waiver appears once, that accepting shows decompiled code, that declining shows signatures and does not ask again, that the setting turns it all off, and that a package without an open-source license shows signatures.

## Arrival decisions

### D1. Show original source, then decompiled code when it is allowed, then signatures

Why: original source is what the author wrote, comments included. The two fallbacks let a jump land on something useful when it is not available. Decompiled code is allowed only under the conditions in D5 and D6.

Not taken: original source with signatures as the only fallback, because a package without published source would hide its implementation. Decompiled code only, because it loses comments and can differ in names and structure. Signatures only, because they do not show how anything works. Decompiling whenever original source is missing and nothing says no (the first version of this decision), because some licenses forbid decompiling and the person had no say. Changed on 2026-12-12.

### D2. Download packages automatically

Why: saved repositories are meant to be readable offline, so packages should already be there.

Not taken: a **Restore Packages** button, because jumps into packages would fail until it is tapped. Downloading each package on the first jump into it, because an unvisited package would be missing offline.

### D3. Keep the app read-only

Why: the need is to read and navigate whole solutions.

Not taken: editing and creating projects, which is outside that need. Running code, which is also outside it and which Apple allows only with conditions.

### D4. Use public packages only

Why: it matches how the app clones repositories, anonymously over HTTPS.

Not taken: private package feeds, because they need sign-in and credential storage.

### D5. Decompiling needs a waiver per repository and a setting

Why: some licenses forbid decompiling, and the person reading the repository is the one who knows what they may do. Visual Studio, the VS Code C# extension (earlier versions) and IntelliJ all ask for the same kind of agreement. Per repository, because each repository brings its own packages and its own reason for reading them. The setting lets someone turn decompiling off everywhere.

Not taken: one waiver for the whole app, because it would cover libraries the person has not seen yet. A setting alone with no waiver, because it carries no acknowledgement. Asking on every jump, because it would make reading unbearable. Changed on 2026-12-12.

### D6. Only packages with an open-source license are decompiled

Why: a waiver puts the responsibility on the person, but the app should not offer what a license plainly may forbid. Microsoft's own .NET library license, for one, forbids decompiling. A package manifest declares its license in a standard way, so the app can read it. In a test repository, 426 of 437 packages declared one.

Not taken: letting the waiver cover every package, which is what the IDEs do and which leaves the app ready to decompile code it has been told nothing about. Asking again for each package without an open-source license, because the person cannot judge a license the reader cannot name. Changed on 2026-12-12.

## Settles

None.
