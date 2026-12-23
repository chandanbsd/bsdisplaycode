# 00006 Python language support
date: 2026-12-22

This is milestone 4 of `00005-multilanguage-project-support`, delivered next. It follows the shared checklist and the licensing and verification rules in `00005`. This file adds what is specific to Python. Where the two differ, this file says so under the arrival decisions.

## End state

```mermaid
flowchart LR
    Folder["Folder from Files"] --> Project["Python project on iPad"]
    Git["Saved Git revision"] --> Project
    Project --> Source["Python source: highlight, outline, symbols, references"]
    Project --> Manifests["pyproject.toml, requirements, Poetry, uv"]
    Project --> Frameworks["Django, Flask, FastAPI, SQLAlchemy"]
    Source --> Reader["Browse and follow links offline"]
    Manifests --> Reader
    Frameworks --> Reader
    Std["Pinned CPython source and typeshed stubs"] --> Reader
    Deps["Pinned dependency sources from PyPI"] --> Reader
```

*Everything the reader needs is analysed on the iPad. Standard library and dependency source is downloaded once, for the exact version the project names.*

```mermaid
flowchart TD
    Tap["Tap a name in Python code"] --> Kind{"What is it?"}
    Kind -->|"In the project"| Local["Open the declaration, or list candidates"]
    Kind -->|"Standard library"| Std{"Does Python source exist for it?"}
    Kind -->|"Dependency"| Pin{"Does the project pin an exact version?"}
    Kind -->|"Computed at runtime"| Stay["Stay in place and explain why"]
    Std -->|"Pure Python module"| Lib["CPython source, labelled Source and version"]
    Std -->|"Builtin or C extension"| Stub["typeshed stub, labelled Interface and version"]
    Pin -->|"Yes"| Down["Pinned version from the cache or PyPI, labelled with package and version"]
    Pin -->|"Range only"| NotPinned["Stay in place: dependency is not pinned"]
    Pin -->|"Copy in the repository"| Repo["Open the repository's own copy"]
```

*The reader always says which version and which kind of file it is showing, and never substitutes another version.*

```mermaid
flowchart LR
    Route["@app.get('/orders') or path('orders/', views.orders)"] --> Handler["View or handler function"]
    Handler --> Template["render('orders.html') to template"]
    Handler --> Model["Order model"]
    Model --> Related["ForeignKey or relationship('Customer') to Customer model"]
```

*Framework relationships come from rule packs, which are data. A reader can import a pack for a convention the built-in ones don't cover.*

### Python source

- [ ] Files ending in `.py` and `.pyi` open as highlighted source with line numbers in every existing theme. Opening a folder and cloning the same revision show the same Python files. Python sits beside Swift, C#, C-family and Markdown files in a mixed repository without losing any of their features.
- [ ] A file outline lists modules' classes, functions, methods, nested definitions and module-level constants and type aliases. Symbol search finds them across the workspace. Docstrings are shown at the declaration.
- [ ] Readers can go to a definition and find references for names that resolve through scope, imports, relative imports, packages and namespace packages, `src` layouts, `__all__`, class and instance attributes, decorators, properties, dataclasses, async code, type annotations, `match` statements and comprehension scopes. Branches under `if TYPE_CHECKING:` and platform or version checks keep every branch's declarations reachable.
- [ ] Readers can explore base classes, subclasses and overrides, and follow callers and callees where the code establishes them. Results identify the file and enclosing class or function. Back restores the reading position.
- [ ] Names that depend on runtime behaviour (`getattr`, monkey-patching, `exec`, dynamically built classes, star imports from unresolvable modules) never produce a guessed jump. Several matching declarations are shown as candidates. Insufficient evidence leaves the reader in place with the reason.
- [ ] Highlighting stays correct for indentation-sensitive code, f-strings with nested quotes and expressions, triple-quoted and raw strings, decorators, type annotations, `match`, the walrus operator and Python 2 style files. An unfamiliar or malformed construct degrades to plain text for that span and never crashes or stops the file from opening.

### Projects, packaging and dependencies

- [ ] The reader understands `pyproject.toml` (`[project]`, `[tool.poetry]`, `[tool.uv]` including workspaces, dependency groups and extras, build backend, `requires-python`, scripts and entry points), `requirements*.txt` including `-r` and `-c` includes, `poetry.lock` and `uv.lock`. Readers can browse packages, source roots, entry points, dependency groups and their relationships. A console-script entry point leads to its function.
- [ ] `setup.py`, `setup.cfg` and `conftest.py` are readable as source. Their dynamic contents are never evaluated, so metadata they compute is reported as not determinable.
- [ ] Standard library names open CPython source where Python source exists and a typeshed stub for builtins and C extensions. The reader labels which kind it is showing. The CPython version comes from the project's stated Python version (`requires-python` or `.python-version`). If the project states none, the reader says so and does not pick one.
- [ ] Dependency names open the exact version the project pins in a lock file or an `==` pin, downloaded from PyPI for offline use. Wheels are used where they carry Python source, with the source distribution as the fallback. A dependency with only a version range is listed as not pinned and does not open. Dependencies vendored in the repository, or an installed `site-packages` inside it, open as they are.
- [ ] Downloaded standard library, stub and dependency source stays readable across launches without a connection. A missing download leaves local reading available and says what to download.
- [ ] Opening a project never runs its code, build backend, install hooks, `setup.py`, import hooks or test configuration.

### Frameworks

- [ ] The reader recognises Django, Flask, FastAPI and SQLAlchemy in a project, including several in one workspace. Each has a built-in rule pack.
- [ ] Django: URL patterns lead to views, including class-based views, `include()` chains and named routes. `render` and template names lead to templates. Models, `ForeignKey`, `ManyToManyField`, `OneToOneField` and string model references lead to model classes. Settings such as `INSTALLED_APPS` lead to apps.
- [ ] Flask: `@app.route`, blueprints and `add_url_rule` lead to handler functions, and `render_template` leads to templates.
- [ ] FastAPI: `@app.get`, `@router.post` and the other route decorators lead to handler functions, `include_router` is followed, and `Depends(...)` leads to its function.
- [ ] SQLAlchemy: `relationship("Name")`, `ForeignKey("table.column")` and `__tablename__` link mapped classes, tables and columns.
- [ ] The rule schema gains the relationship kinds these packs need, while rule packs written for the current schema continue to load and behave as before. Readers can import and remove Python packs the same way as the Apple packs. Rules stay data only. They cannot run scripts, reach the network or read outside the project. A computed value stays unresolved and conflicting rules show their candidates.
- [ ] Where a framework relationship cannot be expressed as data, the limitation is reported and the engineer decides what to do before any code-based fallback is added.

### Delivery, licensing and verification

- [ ] The work is a stack of pull requests as in `00005`: this specification, then the decisions PR, license entries, Python parsing and highlighting, symbol navigation, project files and dependencies, standard library and dependency sources, the rule schema and framework packs, then integration and performance verification. The first PR targets `main` and each next PR targets the one below it. Documentation PRs follow acceptance of the code.
- [ ] CPython source, typeshed and each downloaded dependency's licence is reviewed and recorded with a version and verified integrity before the app offers it. Downloaded material is fetched into the cache and is never bundled in the app.
- [ ] Automated tests cover each layer. A check in the running iPad app uses real projects, one for each framework and one mixed-language repository. It covers a correct jump, an ambiguous jump, an unresolved jump, a framework relationship, a dependency jump, an imported rule, an offline reopen and an edit that moves a declaration. Indexing time, peak memory and reading responsiveness on a large project are recorded.
- [ ] The report against this file includes regression results for Swift, C-family, C# and Markdown and for rule packs written for the current schema, and lists every unsupported case with the reason and what the reader sees.

## Arrival decisions

### D1. Python is delivered next, ahead of JavaScript/TypeScript and Rust
Why: The engineer asked for it, and the shared providers and indexing from the Swift stack are on `main`, so nothing blocks it. `00005` is amended so the table reads Swift, Python, JavaScript/TypeScript, Rust, then the rest.
Not taken: Keeping `00005`'s order, which would have made Python wait behind two other languages.

### D2. The whole row-4 milestone is in scope, built as a stack of PRs
Why: `00005` says a row is finished only when its shared checklist and ecosystem are covered, and a reduction in coverage needs explicit review.
Not taken: Delivering the reading core now and leaving projects, dependencies and frameworks for later. It would leave Python below the agreed coverage.

### D3. Standard library jumps use CPython source and typeshed stubs, both pinned and downloaded
Why: Pure-Python modules have real source, but builtins and C extensions only have declarations in typeshed. Using both resolves every standard name and says honestly which kind of file the reader is looking at. Pinning to the project's Python version honours "never silently substitute another version".
Not taken: CPython source only, because `len`, `int` and `str` would never resolve. typeshed only, because the reader would never see an implementation.

### D4. Dependencies open only at an exact pinned version
Why: A lock file or `==` pin is the only thing that establishes which version the project uses. Opening anything else would be a guess.
Not taken: Letting the reader pick a version for a range-only dependency. It adds a picker and an "unverified" state, and makes jumps depend on a choice the project doesn't make.

### D5. Framework relationships are data: the rule schema gains new relationship kinds
Why: Built-in Python packs and packs a reader imports run through the same engine, so contributors and readers can extend framework support without a rebuild, and rules can still never run code. This keeps decision D5 of `00005`.
Not taken: A hand-written analyzer per framework, which only the app could extend. Templates only, which doesn't connect routes to views and models as the milestone requires.

### D6. Python is parsed with a hand-written lexer and indexer
Why: It matches the Swift and C-family providers and adds no dependency or licence entry to the app.
Not taken: A bundled tree-sitter grammar and runtime. It could be more precise on edge cases but adds two dependencies to review and build, and a different foundation from every other language.

## Settles

- ADR: Framework rules are versioned, data-only relationship descriptions. They cannot run scripts, reach the network or read outside the project, and rule packs written for an older schema version keep loading. Written in the decisions PR from `baseline/adr/TEMPLATE.md`.
- Amendment to `00005`: the milestone table order (see D1). Applied in this PR.
