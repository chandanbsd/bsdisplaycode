# 00002 Reader color themes
date: 2026-12-07

C# source is hard to read in dark mode. Every identifier is blue and underlined, and the other colors are unrelated iOS system colors. The reader gets three editor themes that readers already know, and quiet but still tappable identifiers.

## End state

```mermaid
stateDiagram-v2
    [*] --> System
    System: System (default), Light or Dark+ by the iPad's appearance
    System --> Light: user picks
    System --> DarkPlus: user picks
    System --> Monokai: user picks
    DarkPlus: VS Code Dark+
    Monokai: Sublime (Monokai)
    Light --> System: user picks
    DarkPlus --> System: user picks
    Monokai --> System: user picks
```

The user can also move directly between Light, Dark+ and Monokai.

```mermaid
flowchart LR
    File["One C# file"] --> Parse["Parse its syntax"]
    Parse --> Roles["Name each token's role, including type, method and other identifier"]
    Roles --> Theme["Color by the active theme"]
    Theme --> Page["Code page: no underlines, identifiers still tappable"]
```

- [ ] The user can choose System, Light, VS Code Dark+ or Sublime (Monokai). System is the default, and the choice is kept across launches.
- [ ] System shows Light when the iPad is in light appearance and Dark+ when it is in dark appearance, and follows changes while the app is open.
- [ ] Choosing Light puts the whole app in light appearance. Choosing Dark+ or Monokai puts the whole app in dark appearance. A change applies to the open page at once.
- [ ] The code page uses the active theme's background, text, line number and syntax colors.
- [ ] No identifier is underlined or shown in link blue. Tapping an identifier still goes to its definition as before.
- [ ] Types, methods, other identifiers, control keywords and other keywords are colored apart where the theme gives them different colors.
- [ ] Markdown pages keep their current styling and follow the app's light or dark appearance.
- [ ] Verified in the running app in an iPad simulator: each of the four choices, a relaunch, a system appearance change, and a definition jump with Back.

### Palettes

| Role | Light | Dark+ | Monokai |
|---|---|---|---|
| Background | `#FFFFFF` | `#1E1E1E` | `#272822` |
| Plain text and punctuation | `#000000` | `#D4D4D4` | `#F8F8F2` |
| Line numbers, at 55% opacity | `#237893` | `#858585` | `#90908A` |
| Keyword | `#0000FF` | `#569CD6` | `#F92672` |
| Control keyword (`if`, `return`) | `#AF00DB` | `#C586C0` | `#F92672` |
| Preprocessor directive | `#0000FF` | `#569CD6` | `#F92672` |
| String and character | `#A31515` | `#CE9178` | `#E6DB74` |
| Number | `#098658` | `#B5CEA8` | `#AE81FF` |
| Comment | `#008000` | `#6A9955` | `#75715E` |
| Type | `#267F99` | `#4EC9B0` | `#66D9EF`, italic |
| Method | `#795E26` | `#DCDCAA` | `#A6E22E` |
| Other identifier | `#001080` | `#9CDCFE` | `#F8F8F2` |

## Arrival decisions

### D1. Follow the system until the user picks a theme
Why: a first launch matches the iPad, and the reader can still lock in any of the three themes. System stays available as a choice, so picking a theme can be undone.
Not taken: a three-way choice with a fixed default, which ignores the iPad's appearance. System appearance only, which leaves no way to read in Monokai.

### D2. Offer VS Light+, VS Code Dark+ and Sublime's Monokai
Why: these are schemes readers know from their editors, and Light+ and Dark+ read as one family.
Not taken: an Xcode-style light theme, which would not match Dark+. Sublime's Mariana, because Monokai is the scheme meant by "Sublime".

### D3. A theme colors the code page and sets the app's light or dark appearance
Why: a light code page under a dark toolbar and sidebar would clash.
Not taken: coloring only the code page, which allows that clash. Tinting the toolbar, sidebar and Markdown for each theme, which is much more design work than this change calls for.

### D4. Identifiers carry no link styling
Why: most C# tokens are identifiers, so any mark on all of them is noise. Type and method colors already read as names that can be followed.
Not taken: a faint dotted underline, which brings much of the noise back. A cue only on hover or press, which needs interaction states the text view does not provide.

### D5. Tell types and methods apart from syntax position in the one file
Why: where a name sits says what it is in most cases, and pages stay as fast to open as now. A rare ambiguous name, such as `Console` in `Console.WriteLine`, may get the other identifier color.
Not taken: a full semantic model, exact but needing the whole project on every page open. No type and method colors, which loses much of what makes Dark+ and Monokai recognizable.

### D6. Record the themes in the design system, with renders
Why: a palette has to be seen to be followed, and later UI work should not add colors that clash with it.
Not taken: values without renders, which loses the visual reference. No design system, which leaves the colors defined only in code.

## Settles

- Design system (new, level `renders`): the three themes with the palettes above, which theme applies when, the app appearance each one sets, and no link styling on identifiers in code.
