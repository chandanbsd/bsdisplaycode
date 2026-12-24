# Browse a Files folder
covers: opening a folder from Files and reading its supported files through the sidebar

## What it is and why

Open a project folder that is already available in Files. Code Reader lists its source, project, configuration, resource and Markdown files in the sidebar and shows the selected one.

## Who can use it

Anyone using Code Reader who can select the folder in the system Files picker.

## What a person can do

```mermaid
flowchart LR
    Open[Open Folder] --> Pick[Choose a folder in Files]
    Pick --> Browse[Browse Files sidebar]
    Browse --> Read[Select a file]
    Read --> Back[Return to Library]
```

1. Choose **Open Folder** from the library or the empty reading pane and pick a directory in Files.
2. Select a file under **Files**. When the folder holds [Java](java-reader.md), [Apple](swift-and-apple-reader.md), [Python](python-reader.md), [Rust](rust-reader.md) or [Go](go-reader.md) projects, sections above it list them, and **Frameworks** lists the [rule packs](framework-rules.md) that apply. A root `README.md` opens first if present. Otherwise the app picks the first supported path. When Split View is active, sidebar selections open in the second pane and both open files are marked in the sidebar.
3. Use **Back** when available to return to the prior reading location or **Library** to choose another project. In Split View, use the second pane's **Back** to return to the file previously shown there.

## When things go wrong

- **No Source Files** means there are no visible supported source, project, configuration, resource, or Markdown documents in the selected location. Try the folder that contains the project.
- If the folder cannot be read, an alert says so and the project that was open stays. Use **Open Folder** to pick another one.

## Limits today

Opening a folder with C# files also starts a [package download](package-downloads.md). A folder stays open until you leave it and is not added to **Downloaded**. Hidden files, build output and installed packages are left out, and files added later appear when you open the folder again. [Open a Files folder](../course/01-open-a-files-folder.md)
