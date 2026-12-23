# Read and navigate Python projects
covers: reading Python projects, jumping to definitions, following routes, templates and models of web frameworks, and reading pinned library and standard-library source

## What it is and why

Open a Python project and follow its names through imports, packages and classes. The app never runs the code. It reads the project files to find the version of each library, so the source it opens is the source the project uses.

## Who can use it

Anyone who opens a folder or repository with `.py`, `.pyi` or `.pyw` files. A connection is needed the first time a library file is opened.

## What a person can do

```mermaid
flowchart LR
    Open[Open a Python project] --> Section[Python section in the sidebar]
    Section --> Entry[Open an entry point]
    Section --> Download[Download Dependency Sources]
    Open --> Tap[Tap a name or a string]
    Tap -->|In the project| Definition[Read the declaration]
    Tap -->|Several fit| Choose[Choose Destination]
    Tap -->|Standard library or pinned package| Library[Read its source]
    Open --> Symbols[Find a route by its URL in Symbols]
```

1. Open the project. The **Python** section lists each project with its tool and version, its entry points, its main dependencies and its requirements files.
2. Tap an entry point to open the function it starts.
3. Tap a name to go to its declaration. Relative imports, packages, base classes and type annotations are followed.
4. In Django, Flask, FastAPI and SQLAlchemy projects, tap a string such as a template name, a model in `ForeignKey("shop.Order")` or an endpoint in `url_for("detail")` to open what it names.
5. Open **Symbols** and type part of a URL, such as `/orders`, to find the route.
6. Tap a name from the standard library or a pinned package to read its source. The header shows the package, license and version, and why that version was chosen.
7. Tap **Download Dependency Sources** to fetch every pinned main dependency for reading offline.

## When things go wrong

| What you see | What it means and what to do |
| --- | --- |
| **… is declared but not pinned to one version** | Add a lock file, or pin the package with `==` in a requirements file. |
| **Projects in this workspace pin … to different versions** | The file belongs to none of them, so no version is chosen. |
| **The project states no Python version** | Add `requires-python` or a `.python-version` file. Until then, standard-library names open declarations only. |
| **… is not downloaded yet and there is no connection** | Connect once. The file stays readable afterwards. |
| **… does not match its published SHA-256** | The download was damaged or changed, and was thrown away. Try again. |
| **Could not download: …** in the sidebar | Those packages failed. Tap the button to try again. |

## Limits today

When the type of a value is not written down, the app offers possible matches and does not guess. Source is available for Python 3.8 to 3.15. **Interface (stub)** marks declarations of parts of Python that have no Python source. Names in downloaded files cannot be tapped. Packages come from PyPI only and cannot be removed in the app. [Navigate a Python project](../course/12-navigate-a-python-project.md)
