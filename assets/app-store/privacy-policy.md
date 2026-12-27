# Privacy policy of BS Display Code

Last changed: 27 December 2026

BS Display Code is a source code reader for iPad. **We collect no data about you.** The app has no account, no analytics, no advertising and no server of ours. If you turn on the AI features, the code you ask about goes to the model you choose, and never to us.

## What stays on your iPad

The repositories you clone, the library sources you download, the rule packs you import, your conversations with AI models and your settings are stored on your iPad. Repositories, downloads and conversations are left out of device backups. Removing the app deletes all of it. A folder you open from Files stays where it is, and the app only reads it.

## When the app connects to the internet

Apart from the AI features described below, the app connects only to fetch something you want to read. Each server then sees your IP address and what is requested, as with any download, and handles that under its own privacy policy.

- **Git repositories:** the server of the address you enter, when you clone, pull or refresh branches.
- **Packages and library source:** public package servers and source hosts, such as nuget.org, Microsoft's symbol server, Maven Central, PyPI, crates.io, hex.pm, GitHub, and the servers of the Rust and Go projects. Opening a C# project starts this download by itself. For other languages it starts when you follow a name into a library or tap a download button.

A request names the package and its version. For C# and Go this can include the names of packages that are private to your project. These requests do not contain the code you read.

Links to documentation and websites open in your browser.

## AI features

The AI features are off until you turn them on in Settings. You can turn them off again at any time, for everything or for one repository or folder.

**Who gets your code.** You choose the model:

- **Apple's on-device model** runs on your iPad. Nothing you ask it leaves the iPad.
- **A provider you add**, such as OpenAI, Anthropic, OpenRouter or a server of your own, gets your questions directly from your iPad. Before the first question to each provider, the app says who will receive your code and asks for your permission.

**What is sent.** Only when you ask a question, the provider gets the question, the code it is about with usually the rest of that file, and the earlier messages of that conversation. To answer, a model may ask the app for other files of the open project and its libraries. The app lists the files it looked at. It does not let a model look up files that usually hold passwords or keys, and warns you before you ask about one yourself. Nothing is sent to a provider in the background.

**What happens to it there.** The provider handles it under its own terms and privacy policy, which say how long it is kept and whether it is used for training. We have no contract with these providers for you, and we never see what you send or receive. To have a provider delete something, contact the provider.

**Your API keys** are kept in the Keychain of your iPad. They are sent only to the provider they belong to, and are not synced or backed up to other devices.

**Your conversations** are kept on your iPad until you delete them, one by one or all at once. You can also turn conversation history off.

## Children

The app collects no data from anyone, including children.

## Changes and questions

Changes to this policy appear on this page, and its history is public. For questions, [open an issue](https://github.com/chandanbsd/bsdisplaycode/issues).
