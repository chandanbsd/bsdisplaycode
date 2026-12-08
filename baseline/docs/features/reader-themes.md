# Choose a reader theme
covers: picking System, Light, VS Code Dark+ or Monokai, and what changes on screen

## What it is and why

The **Theme** menu changes the colors of C# source and the light or dark appearance of the app. The three code color sets are named for editors: VS Light+, VS Code Dark+ and Sublime's Monokai.

## Who can use it

Anyone using Code Reader.

## What a person can do

```mermaid
flowchart LR
    Menu[Open the Theme menu] --> Pick[Pick a theme]
    Pick --> See[See code and app appearance change]
    See --> Later[Reopen the app with the same choice]
```

1. Tap **Theme**, the palette button in the reading pane's toolbar.
2. Pick one of the choices. **System** is the default.

   | Choice | C# colors | App appearance |
   | --- | --- | --- |
   | System | Light or VS Code Dark+, matching the iPad | The iPad's |
   | Light | VS Light+ | Light |
   | VS Code Dark+ | VS Code Dark+ | Dark |
   | Sublime (Monokai) | Monokai, with italic type names | Dark |

3. Each open C# page recolors in place, including both panes of Split View when both show C#. The choice is saved for the next launch.

Keywords, control-flow words, strings, numbers, comments, types, methods and other names have their own roles. A theme may give several roles the same color.

## When things go wrong

A name may take a color that does not match what it is, because roles are judged from the open file alone. Definition lookup is unaffected: activate the name as usual.

## Limits today

The four choices are fixed. Themes color the C# page. Markdown follows the app's light or dark appearance and keeps its own styling. [Choose a reader theme in the course](../course/05-choose-a-reader-theme.md)
