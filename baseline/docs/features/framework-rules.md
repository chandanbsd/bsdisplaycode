# Use framework rules
covers: seeing which framework rule packs apply, following strings in code to the files and declarations they name, and importing or removing JSON rule packs

## What it is and why

Frameworks connect code through strings: `Image("Logo")` names an image, and `render_template("home.html")` names a template. Rule packs describe such connections, so tapping the code opens what it names. You can add packs for frameworks of your own.

## Who can use it

Anyone. Built-in packs work by themselves, and anyone can import a pack from Files.

## What a person can do

```mermaid
flowchart LR
    Tap[Tap a call or string that a rule covers] --> Match{What does it name?}
    Match -->|One place| Open[Open it]
    Match -->|Several| Choose[Choose Destination]
    Match -->|Nothing, or computed| Alert[Read the reason]
    Rules[Tap Rules] --> List[See the packs]
    List --> Import[Import Rule Pack]
    List --> Remove[Swipe to remove an imported pack]
```

1. Tap the call's name in Swift, such as `Image` in `Image("Logo")`, or the string itself in Java, Python, Rust and Go.
2. Look at **Frameworks** in the sidebar to see which packs apply to the open project.
3. Tap **Rules** to see every pack with its number of `rules`, `relations` and `results`. Built in are SwiftUI, UIKit, AppKit, Foundation, Core Data & SwiftData, Django, Flask, FastAPI, SQLAlchemy, Axum, Actix Web, Rocket, Tokio, Serde, Go net/http and templates, Gin, Echo and GORM.
4. Tap **Import Rule Pack (JSON)** and pick a file. It is checked, saved on the iPad and used at once.
5. Swipe left on an imported pack and tap **Remove**.

This pack makes `render("home")` in Java open `templates/home.html`:

```json
{
  "schemaVersion": 1,
  "id": "example.templates",
  "displayName": "Page templates",
  "rules": [
    {
      "id": "render",
      "description": "Page template",
      "languages": ["java"],
      "callName": "render",
      "targetPatterns": ["templates/{value}.html"],
      "transforms": ["identity"],
      "destinationKind": "resource"
    }
  ]
}
```

In Python, Rust and Go, a pack needs `relations`, and for Rust and Go schema version 3. The transforms `snakeCase` and `plural` need version 3 in every pack. This one opens `pages/home.html` for `acme::site().open("home")` in Rust. The `results` say that `acme::site` returns an `acme::Page`:

```json
{
  "schemaVersion": 3,
  "id": "example.acme",
  "displayName": "Acme",
  "relations": [
    {
      "id": "page",
      "description": "Page",
      "kind": "resource",
      "language": "rust",
      "callees": ["acme::Page::open"],
      "argument": { "index": 0 },
      "targetPatterns": ["pages/{value}.html"]
    }
  ],
  "results": [
    { "language": "rust", "callees": ["acme::site"], "type": "acme::Page" }
  ]
}
```

## When things go wrong

- **Rule Pack Error** says what is wrong with a pack. It must be at most 1 MB, use schema version `1`, `2` or `3`, have unique names, and use relative patterns without `..`, backslashes or web addresses. A message about missing data means that a field is absent. Every field of the rule in the first example is needed.
- An identifier of a built-in pack cannot be used again. An imported pack with the same identifier as an earlier import replaces it.
- A pack whose `rules` name Python, Rust or Go is accepted, but its rules do nothing there. Use `relations`.
- A string that is computed, as in `Image(name)`, cannot be followed, and an alert says so.

## Limits today

A pack is data. It cannot run anything, use the network or reach outside the open project. [Preview Apple resources and framework rules](../course/10-preview-apple-resources-and-rules.md)
