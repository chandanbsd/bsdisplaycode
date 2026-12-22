# Browse a Files folder
covers: opening a folder from Files and reading its supported files through the sidebar

## What it is and why

Open a project folder that is already available in Files. Code Reader displays the supported source documents in a folder sidebar and shows the selected file in the reading pane.

## Who can use it

Anyone using Code Reader who can select the folder in the system Files picker.

## What a person can do

```mermaid
flowchart LR
    Open[Open Folder] --> Pick[Choose a folder in Files]
    Pick --> Browse[Browse Files sidebar]
    Browse --> Read[Select C# or Markdown]
    Read --> Back[Return to Library]
```

1. Choose **Open Folder** from the library or the empty reading pane and pick a directory in Files.
2. Expand the **Project**, **Frameworks**, or **Files** sections in the sidebar and select a file. A root `README.md` opens first if present. Otherwise the app picks the first supported path. When Split View is active, sidebar selections open in the second pane and both open files are marked in the sidebar.
3. Use **Back** when available to return to the prior reading location or **Library** to select another project. In Split View, use the second pane's **Back** to return to the file previously shown there.

## When things go wrong

- **No Source Files** means there are no visible supported source, project, configuration, resource, or Markdown documents in the selected location. Try the folder that contains the project.
- If Files or a read operation reports an error, the app shows an alert. Dismiss it and use **Open Folder** to select a readable folder.

## Limits today

Opening a folder with C# files also starts a [package download](package-downloads.md). Folder selection lasts for the current workspace. The Downloaded list contains Git repositories. Project settings and assemblies can inform C# lookup, and the sidebar is reserved for supported reading formats. [Open a Files folder](../course/01-open-a-files-folder.md)
