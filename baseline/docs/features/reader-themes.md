# Choose a reader theme
covers: picking System, Light, VS Code Dark+ or Monokai, and what changes on screen

## What it is and why

The **Theme** menu changes the syntax colors of code pages and the light or dark appearance of the app. The three code color sets are named for editors: VS Light+, VS Code Dark+ and Sublime's Monokai.

## Who can use it

Anyone using Code Reader.

## What a person can do

```mermaid
flowchart LR
    Menu[Open the Theme menu] --> Pick[Pick a theme]
    Pick --> See[See code and app appearance change]
    See --> Later[Reopen the app with the same choice]
```

1. Tap **Theme**, the palette button in the toolbar.
2. Pick one of the choices. **System** is the default.

   | Choice | Code colors | App appearance |
   | --- | --- | --- |
   | System | Light or VS Code Dark+, matching the iPad | The iPad's |
   | Light | VS Light+ | Light |
   | VS Code Dark+ | VS Code Dark+ | Dark |
   | Sublime (Monokai) | Monokai, with italic type names | Dark |

3. Open code pages change color in place, in both panes of Split View. The choice is saved for the next launch.

C#, Swift, Objective-C, C, C++, Metal, Java, Python, Rust, Go, TOML, JSON, XML, INI, requirements, `go.mod` and `.xcconfig` files are colored. Other files, such as `.csproj`, Gradle, YAML and page templates, use one text color. Keywords, control-flow words, strings, numbers, comments, types, methods and other names have their own roles. A theme may give several roles the same color.

## When things go wrong

A name may take a color that does not match what it is, because roles are judged from the open file alone. Definition lookup is unaffected: tap the name as usual.

## Limits today

The four choices are fixed. Themes color code pages. Markdown and Apple resource previews follow the app's light or dark appearance and keep system styling. [Choose a reader theme in the course](../course/05-choose-a-reader-theme.md)
