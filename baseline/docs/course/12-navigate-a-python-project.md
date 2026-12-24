# Navigate a Python project
covers: reading Python project files, following Python names through scopes, imports and classes, following framework literals and routes, and opening pinned standard-library and dependency source

## The flow

```mermaid
flowchart TD
    Manifests[pyproject.toml, requirements, lock files, .python-version] --> Summary[PythonProjectSummary]
    Summary --> Roots[Import roots]
    Files[.py, .pyi, .pyw] --> Index[WorkspaceIndex]
    Tap[Tap a name or string] --> Rule{Framework relation?}
    Rule -->|Yes| Target[Template, model, view, module or table]
    Rule -->|No| Resolver[PythonResolver]
    Index --> Resolver
    Roots --> Resolver
    Resolver -->|One| Open[Open it]
    Resolver -->|Several| Choose[Choose Destination]
    Resolver -->|Outside the workspace| Pin{Which source?}
    Summary --> Pin
    Pin -->|Declared and pinned| PyPI[Package from PyPI]
    Pin -->|Standard library| CPython[CPython file or typeshed stub]
    Pin -->|Not known| Reason[Reason in an alert]
```

The code is never imported or run. When the source does not settle what a name means, the reader sees candidates or a reason. [Following a name](../architecture/README.md#follow-a-name), [outside the workspace](../architecture/README.md#look-outside-the-workspace-for-java-python-and-swift)

## Walkthrough

1. `PythonProjectParsers` reads `pyproject.toml` (standard, Poetry and uv tables), requirements files, `uv.lock`, `poetry.lock` and `.python-version`. From them come projects, entry points, dependencies, pins and import roots. [Parsers](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonProjectParsers.swift), [project](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonProject.swift)
2. Python marks blocks by indentation, so `PythonIndexer` closes a scope when a line is indented no further than its header:

   ```swift
   while scopes.count > 1, scope.headerIndent >= line.indent { scopes.removeLast() }
   ```

   Classes, functions and variables become declarations. Parameters, loop variables and imports become `PythonFileFacts`, so symbol search is not flooded with them. The indexer is one `struct` spread over several files with `extension`. [Indexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonIndexer.swift), [facts](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonFileFacts.swift)
3. `PythonResolver` works with what a name can denote, an enum of possible things:

   ```swift
   indirect enum Entity: Hashable {
       case module(path: String)
       case symbol(SymbolDeclaration)
       case local(PythonBinding, file: String)
       case instance(of: SymbolDeclaration)
   ```

   It looks through the local scope, enclosing functions, the module and builtins. The body of a class is skipped for functions inside it, as in Python. Imports are followed to files, including relative, aliased and star imports and packages without `__init__.py`. [Resolver](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonResolver.swift)
4. For `order.total`, the type of `order` comes from an annotation or from `order = Order(...)`. Members are searched in Python's own order of base classes, called C3. If the type is unknown, classes with such a member are offered as possible matches. [Hierarchies](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonResolver+Hierarchies.swift)
5. Strings can lead somewhere too. A *relation* in a rule pack names the function by its full path, so a project's own `render` is never mistaken for Django's:

   ```swift
   FrameworkRelationRule(
       id: "flask.render-template", description: "Flask template", kind: .resource,
       callees: ["flask.render_template", "flask.templating.render_template"],
       argument: FrameworkArgumentSelector(index: 0, label: "template_name_or_list"), targetPatterns: templates
   ),
   ```

   Packs exist for Django, Flask, FastAPI and SQLAlchemy. `FrameworkRelationNavigator` also lists routes, so **Symbols** finds a view by its URL. It serves Python, Rust and Go, and asks each language's resolver what the code around a string means. [Python packs](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonFrameworkPacks.swift), [navigator](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRelationNavigator.swift)
6. A name that leaves the workspace becomes a dotted path, such as `os.path.join`. `PythonSourceStore` asks first whether a declared dependency provides it, and then the standard library. [Source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourceStore.swift)
7. A dependency opens only at a version that the project fixes. The nearest folder wins. Within a folder, a lock file outranks a requirements file, which outranks the manifest. The archive from PyPI must match its published SHA-256:

   ```swift
   guard actual == expected else {
       throw PythonPackageError.integrity("\(file.filename) does not match its published SHA-256, so it was discarded.")
   }
   ```

   Requests for the same release share one download. [Package store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonPackageStore.swift)
8. The Python version comes from the nearest `.python-version` or `requires-python`. An exact release opens that tag of CPython. A series or range opens a pinned commit, and the header says how it was chosen. Builtins and C extensions have no Python source, so they open a typeshed *stub*, a file of declarations. [Pins](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourcePins.swift)
9. Library files are fetched one at a time as a lookup needs them, and each library has its own index. A dependency can hand a name on to another one, up to three times.
10. An entry point in the sidebar, such as `shop.cli:main`, is resolved like an import and opens the function. **Download Dependency Sources** fetches every pinned main dependency for offline reading. [Sidebar section](../../../App/Views/Sidebar/PythonProjectSection.swift)

## Alternatives and why this one

- The project could be imported to see what names mean. The indexer never imports, evaluates or runs anything, as its comment says, because the code is untrusted.
- An unpinned dependency could open its newest release. The lookup explains what to pin instead, because the resolver never chooses between versions by guessing.
- Downloads could follow a branch of CPython. A branch moves, so the source is taken from a commit or a release tag, and each pinned commit is recorded with its license in the [inventory](../../../THIRD_PARTY_INVENTORY.json).

## Pitfalls and failure modes

- Types come from hints. A value returned by a function has no known type, and its members are only possible matches.
- `>=2,<3` is a range and pins nothing. Use a lock file or `==`.
- Two projects that pin different versions are a conflict for a file that belongs to neither, and no version is chosen.
- Without a stated Python version, standard-library names open the typeshed stub, and the header says why.
- Downloaded Python files open without tappable names.
- Offline, a file that was never fetched gives an alert. Files that were fetched stay readable.

## Practice

- Trace `self.save()` when only a base class declares `save`. Expected answer: `self` is an instance of the enclosing class, and the C3 order leads to the base.
- Trace `yaml.safe_load` in a project that pins `PyYAML==6.0.1`. Expected answer: the alias table maps `yaml` to `PyYAML`, and that release opens.
- Trace `url_for("shop.detail")` in a Flask app. Expected answer: the relation takes the last part, `detail`, and opens the function that a route decorates.
