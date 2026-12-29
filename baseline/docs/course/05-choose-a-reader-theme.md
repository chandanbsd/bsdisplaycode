# Choose a reader theme
covers: choosing a reader theme, from the Theme menu to colored code, the app appearance and the saved choice

## The flow

```mermaid
flowchart LR
    Menu[Theme menu] --> Stored[ThemeChoice in user defaults]
    Stored --> Window[Light or dark override on every window]
    Stored --> Theme[CodeTheme]
    System[iPad appearance] -->|System choice| Theme
    Highlighter[Highlighter of the language] --> Roles[Spans with a SyntaxRole]
    Roles --> Paint[Attributed text]
    Theme --> Paint
```

One choice drives two things: the appearance of the app and the colors of code. Highlighters name roles, and only the theme knows colors. [Architecture flow](../architecture/README.md#color-a-code-page)

## Walkthrough

1. `ThemeChoice` is an enum backed by text, so SwiftUI's `@AppStorage` can keep it in user defaults and redraw whatever reads it.

   ```swift
   @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
   ```

   [Screen](../../../App/Views/ReaderScreen.swift), [theme](../../../App/Views/ReaderTheme.swift)
2. `.onChange(of: themeChoice, initial: true)` runs at the start and after each change. It sets the appearance on the windows:

   ```swift
   for window in scene.windows { window.overrideUserInterfaceStyle = interfaceStyle }
   ```

3. `codeTheme(for:)` picks a table of colors. Only **System** looks at the current appearance. The values are those of the [design system](../../design-system/README.md).
4. A highlighter returns `HighlightSpan` values. The role is an enum, `SyntaxRole`, so Swift makes the theme handle each one:

   ```swift
   let value = switch role {
   case .keyword: keyword
   case .controlKeyword: controlKeyword
   ```

   A role without a color would not compile. C# spans arrive as JSON and are decoded into the same type. [Highlight span](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Highlighting/HighlightSpan.swift)
5. Which highlighter runs depends on the language. Roslyn colors C#. The providers of `ReaderIntelligence` color Swift, C-family, Metal, Java, Python, Rust, Go, Elixir, Lua, YAML, TOML, Dockerfiles and unit files. `ConfigHighlighter` colors other configuration, such as `.xcconfig`, INI, requirements files, `go.mod`, lock files, shell scripts, JSON and XML formats. A Java name is a type when it starts with a capital letter, and most other languages use similar rules:

   ```swift
   let role: SyntaxRole = token.text.first?.isUppercase == true ? .type : isCall ? .method : .identifier
   ```

   In Go a capital only means that other packages can see a name, so a type is known by where it stands.

   [Java provider](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaLanguageProvider.swift), [config highlighter](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Highlighting/ConfigHighlighter.swift)
6. `CodeText` builds the attributed text: colors, italic types in Monokai, links on names, and line numbers inserted from the last line to the first. `CodeTextView` builds it again only when the page, text size or theme changes. `PositionedTextView` then restores the character that was at the top. The dots and highlighted lines of [conversations](15-ask-a-model-about-code.md) are changed in the text that is already shown, which keeps its length. [Code text](../../../App/Views/Reading/CodeText.swift), [code view](../../../App/Views/Reading/CodeTextView.swift)

## Alternatives and why this one

- SwiftUI's `preferredColorScheme` could set the appearance. The override on the windows also reaches sheets and popovers, and lets **System** take over again, as the comment on `applyToWindows` says.
- C# colors could use the semantic model that definition lookup uses. The engineer **confirmed on 2026-12-24** the reason for syntax alone: a page then needs only its own file, with no project to compile.

## Pitfalls and failure modes

- Position can differ from meaning. In C#, `Console` in `Console.WriteLine` is colored as an identifier.
- A C# span with a role that Swift does not know makes the whole answer unreadable, and the page has no colors. The test `UsesOnlyRolesTheAppKnows` guards this.
- Files without a highlighter, such as `.csproj`, Gradle scripts, HTML, `go.sum` and page templates, are drawn in the theme's text color.
- Markdown and resource previews follow the app's appearance and not the code theme.
- User defaults are an API that Apple asks apps to declare. The [privacy manifest](../../../App/PrivacyInfo.xcprivacy) does so with reason `CA92.1`.

## Practice

- Trace the roles in `var total = order.Sum();`. Expected answer: `var` is a keyword, `total` and `order` are identifiers, and `Sum` is a method.
- Trace choosing Monokai and then System on an iPad in light appearance. Expected answer: a dark override with Monokai colors, then no override and the Light colors.
- Add a role for property names. Expected answer: a case in `SyntaxRole`, a color in `CodeTheme` and its three tables, the highlighters that use it, and the list of roles in `HighlighterTests`.
