# Choose a reader theme
covers: choosing a reader theme, from the Theme menu to colored C#, the app appearance and the saved choice

## The flow

```mermaid
flowchart LR
    Menu[Theme menu] --> Stored[Saved ThemeChoice]
    Stored --> Window[Window light or dark override]
    Stored --> Theme[CodeTheme colors]
    System[iPad appearance] -->|System choice| Theme
    Parse[Roslyn syntax roles] --> Paint[Attributed UIKit text]
    Theme --> Paint
```

One saved choice drives two things: the appearance of the whole app and the colors of the C# page. The parser names roles and the theme supplies colors. [Architecture flow](../architecture/README.md#color-a-c-page)

## Walkthrough

1. `ThemeChoice` is a Swift enum with a `String` raw value, which lets the `@AppStorage` property wrapper save it in user defaults and redraw the view when it changes. A SwiftUI `Picker` inside a `Menu` writes to it through the `$themeChoice` binding.

   ```swift
   @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
   ```

   [SwiftUI screen](../../../App/CodeReaderApp.swift), [theme choice](../../../App/ReaderTheme.swift)
2. `.onChange(of: themeChoice, initial: true)` runs once when the screen appears and again on each change. It sets a UIKit override on every window. A code comment gives the reason: sheets and popovers follow, and System can take over again.

   ```swift
   window.overrideUserInterfaceStyle = choice.interfaceStyle
   ```

   System maps to `.unspecified`, Light to `.light`, and the other two to `.dark`. [SwiftUI screen](../../../App/CodeReaderApp.swift)
3. `codeTheme(for:)` picks a `CodeTheme`, a struct of RGB integers. Only System reads `@Environment(\.colorScheme)`, SwiftUI's current light or dark value. It picks Light or Dark+.

   ```swift
   case .system: appearance == .dark ? .darkPlus : .light
   ```

   [Theme tables](../../../App/ReaderTheme.swift)
4. `reader_highlight` walks Roslyn tokens and trivia (comments and directives). Control-flow keywords get `controlKeyword`. An identifier's role comes from its parent syntax node: a declared class is a `type`, an invoked name is a `method`, a name in a type-only position is a `type`, names in `using` directives and namespace declarations are `text`, and the rest are `identifier`. A C# `switch` expression matches on node types.

   ```csharp
   BaseTypeDeclarationSyntax or DelegateDeclarationSyntax or TypeParameterSyntax or
   ConstructorDeclarationSyntax or DestructorDeclarationSyntax => "type",
   MethodDeclarationSyntax or LocalFunctionStatementSyntax => "method",
   ```

   [AOT exports](../../../Native/Semantics/Exports.cs)
5. `CodeTextView` is a `UIViewRepresentable`, the SwiftUI wrapper for a UIKit view. `updateUIView` rebuilds the `NSAttributedString` when the page, text size or theme changes. It colors each span, applies italics to types in Monokai, and adds a link where the span says so. An empty `linkTextAttributes` leaves links in their role color.

   ```swift
   textView.linkTextAttributes = [:]
   ```

   When a theme change rebuilds the text on the same page, `PositionedTextView` uses the pane's saved character and vertical offset to restore the reading position after layout. [Code view](../../../App/CodeTextView.swift)

## Alternatives and why this one

- SwiftUI's `preferredColorScheme` could set the appearance. The window override is used so that sheets and popovers follow and System can take over again, as the comment above `apply` says. [SwiftUI screen](../../../App/CodeReaderApp.swift)
- The highlighter could use a semantic model, as definition lookup does, to tell more names apart. **Inferred** rationale for judging by syntax position is that opening a file then needs only that file, with no project or reference assembly loading. [AOT exports](../../../Native/Semantics/Exports.cs)

## Pitfalls and failure modes

- Syntax position can differ from meaning. `Console` in `Console.WriteLine` is colored as an identifier, and calling a delegate variable colors it as a method.
- A highlight `kind` the theme does not know falls through to the plain text color. A new role needs a case in both `Exports.cs` and `CodeTheme.color(for:)`.
- A span can carry a link while looking like a keyword or plain text, for example `var` or a name in a `using` directive.
- Saving the theme choice uses user defaults, which Apple treats as a required-reason API. The privacy manifest declares it with reason `CA92.1`. [Privacy manifest](../../../App/PrivacyInfo.xcprivacy)
- Themes color the C# page. Markdown Source and Rendered follow the app appearance. [SwiftUI screen](../../../App/CodeReaderApp.swift), [Markdown view](../../../App/MarkdownView.swift)

## Practice

- Trace the roles in `var total = order.Sum();`. Expected answer is `var` as keyword, `total` and `order` as identifier, and `Sum` as method.
- Trace choosing Monokai and then System on an iPad in light appearance. Expected answer is a dark override with Monokai colors, then no override with Light colors.
- Add a distinct role for property declaration names. Expected answer is a case in `IdentifierRole`, a color in each `CodeTheme` and a case in `color(for:)`.
