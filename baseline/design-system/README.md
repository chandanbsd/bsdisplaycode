# BS Display Code design system
level: renders

The app is built from standard SwiftUI and UIKit components with system styling. The code page has three themes taken from editors readers know, and rendered Markdown has a few colors of its own. See [the render](renders/code-themes.html).

## Icon

The brace bull: a bull's head between curly braces, a play on "BS". It is the app icon, on the Home Screen and the App Store, in light and dark appearance. The source is [`assets/logo/app-icon.svg`](../../assets/logo/app-icon.svg).

It uses the Sublime (Monokai) colors: background `#272822`, braces `#F92672`, head `#F8F8F2`, muzzle and inner ears `#AE81FF`, horns and nose ring `#E6DB74`.

## Themes

The reader offers four choices. System is the default.

| Choice | Code theme | App appearance |
|---|---|---|
| System | Light or VS Code Dark+, by the iPad's appearance | The iPad's |
| Light | VS Light+ | Light |
| VS Code Dark+ | VS Code Dark+ | Dark |
| Sublime (Monokai) | Monokai | Dark |

A theme colors the code page only. Everything else follows the app appearance the choice sets. Rendered Markdown uses its own light and dark colors for links, code backgrounds and borders; the rest of the app keeps system styling.

## Colour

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

## Links in code

Identifiers that can be tapped carry no underline and no link color. They look like their role.

## Diagrams in rendered Markdown

A ` ```mermaid ` block in rendered Markdown is drawn as a diagram. It uses Mermaid's `default` theme when the app appearance is light and its `dark` theme when it is dark, and switches with the appearance. Colors and styles an author sets in the diagram's own source still apply.

A diagram shrinks to fit the page column and is never stretched past its natural size. Tapping it opens a full-screen sheet with pinch to zoom and a **Done** button. A diagram that cannot be drawn shows the line "Diagram couldn't be drawn." above its original code block.
