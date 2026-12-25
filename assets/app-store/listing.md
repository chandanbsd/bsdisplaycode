# App Store listing

The text for App Store Connect, one section for each field. Upload the pictures in `ipad-13/` in the order of their
numbers as the 13-inch iPad screenshots. Smaller iPads use the same set.

## Name

BS Display Code

## Subtitle

Read and navigate source code

## Promotional text

Clone a public Git repository, tap any name and land on its definition, even inside the libraries it uses. Eleven languages, two panes, and it all works offline.

## Description

BS Display Code is a code reader for iPad. Open a folder from Files or clone a public Git repository, then read it the way you would in an editor on your desk: tap a name, land on its definition, tap Back.

FOLLOW THE CODE
• Tap a name to open its definition in Swift, C#, Python, Rust, Go, Java, Elixir, Lua, C, C++ and Objective-C.
• When several places fit, choose the one you mean from a list.
• Search every symbol in the project, or type part of a URL to find the function behind a web route.
• Open the outline of a file and jump to any part of it.

KEEP GOING INTO LIBRARIES
• Read the source of the packages a project depends on, in the version the project uses, for C#, Java, Python, Rust, Go and Elixir.
• Open standard library source for Swift, .NET, Python, Rust, Go and Elixir.
• Download the sources of a project's dependencies ahead of time and read them on a plane.

MADE FOR THE BIG SCREEN
• Put two files side by side. Definitions open in the second pane, so you never lose your place.
• Choose Light, Dark or Monokai colors, or follow the iPad's appearance.
• Text follows the size you set on your iPad.

MORE THAN CODE
• Markdown opens as a formatted page with tables, task lists and working links.
• Preview asset catalogs, string catalogs and property lists of Apple projects.
• See a project's programs, packages, versions and frameworks at a glance.
• Add rule packs that teach the reader the conventions of your own framework.

YOUR REPOSITORIES, OFFLINE
• Clone any public repository over HTTPS, switch branches and pull the latest changes.
• Everything you downloaded stays readable without a connection.

NO ACCOUNT, NO TRACKING
There is no sign-in, no advertising and no analytics. The app only reads: it never builds or runs the code you open.

BS Display Code is open source under the Apache 2.0 license. Private repositories are not supported.

## Keywords

git,reader,viewer,repository,programming,developer,swift,python,rust,golang,java,csharp,markdown

## Support URL

https://github.com/chandanbsd/bsdisplaycode/issues

## Marketing URL

https://github.com/chandanbsd/bsdisplaycode

## Privacy policy URL

Works once `privacy-policy.md` is on `main`:
https://github.com/chandanbsd/bsdisplaycode/blob/main/assets/app-store/privacy-policy.md

## Categories

Primary: Developer Tools. Secondary: Productivity.

## App privacy

Data Not Collected. The app has no account, analytics or advertising, and the developer runs no server.

## Age rating

Answer No or None to every question. Web links open in the browser, not in the app.

## Export compliance

The app uses encryption only through HTTPS as Apple's system provides it, which is exempt.

## Notes for App Review

BS Display Code is a read-only source code reader. No account is needed.

To try it:
1. Tap Clone Repository, enter https://github.com/sharkdp/hexyl and tap Clone.
2. In the sidebar, under Rust, tap the first "main" (examples/simple.rs).
3. Tap Split View in the toolbar, then tap "with_border_style" in the code. Its definition opens in the second pane.
4. Tap "stdout" on line 11. The app downloads the Rust standard library source and opens it at that function. This needs a connection the first time and can take a moment.
5. Tap the magnifying glass to search the project's symbols.

About guideline 2.5.2: the app downloads source code and packages only to show them as text. It never compiles, interprets or runs them, and downloaded content does not change what the app does. Framework rule packs are JSON data and cannot contain code.

About decompiling: when a .NET library has no published source, the app can show C# rebuilt from the library. It asks first, does so only for packages that declare an open-source license, and can be switched off in the Decompiling menu.
