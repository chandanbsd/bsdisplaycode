# Download what a C# project depends on
covers: the automatic download of .NET and NuGet packages, its progress and failures, and retrying

## What it is and why

When you open a folder or repository with C# files, the app downloads .NET and the packages its projects name. Definition lookups can then use them, including when you are offline later.

## Who can use it

Anyone opening a project with C# files. It needs a connection to nuget.org for anything not already on the iPad.

## What a person can do

```mermaid
flowchart LR
    Open[Open a project] --> Progress[Downloading packages N of M]
    Progress --> Done[Capsule disappears]
    Progress --> Failed[N downloads failed]
    Failed --> List[Tap to see names and reasons]
    List -->|Try Again| Progress
```

1. Open a folder or repository, switch branches or tap **Pull**. The download starts by itself. Keep reading while it runs.
2. Watch the capsule at the bottom of the reading area. It counts the downloads and goes away when all succeed.
3. If something failed, tap the warning capsule. **Not Downloaded** lists each name with its reason.
4. Tap **Try Again** to repeat the download, or **Done** to close the list.

## When things go wrong

| Reason shown | What you can do |
| --- | --- |
| nuget.org could not be reached. | Connect, then tap **Try Again**. |
| It isn't on nuget.org. Private packages aren't supported. | Read without it. Names from that package may not resolve. |
| nuget.org has no version matching … | Check the version the project names. |
| The download from nuget.org did not finish. | Tap **Try Again**. |
| A project file could not be read. | The download stopped early. Tap **Try Again**. |
| It could not be saved on this iPad. | Check free storage, then tap **Try Again**. |
| It is too large to unpack. | The package is refused. Read without it. |

## Limits today

Only nuget.org is used. A project file that cannot be read is skipped without an entry in the list. Downloaded packages stay on the iPad, are shared between projects and cannot be removed in the app. [Java](java-reader.md) and [Python](python-reader.md) sources download only when you ask for them. [Download walkthrough](../course/07-download-what-a-workspace-needs.md)
