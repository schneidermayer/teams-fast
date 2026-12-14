# teams-lite

Native macOS chat with a two-account offline demo and an optional [Microsoft Graph preview](docs/INTEGRATION.md). Cedar and Harbor keep separate drafts, unread counts, search results and reading positions, even when chat IDs overlap.

**AI-assisted pull requests and contributions from coding agents are welcome.** [Contribute](CONTRIBUTING.md) a fix, test or design improvement using the demo. No Microsoft account required.

![teams-lite offline demo](docs/assets/demo-window.png)

## Run

Use macOS 14+ and Swift 6+. There are no third-party packages.

```sh
swift test
swift run teams-lite --demo
```

Without `--demo`, the app also restores previously connected accounts from local storage. Both launch modes start offline.

To compare one and two workspaces using fictional data, run `swift run -c release teams-lite --benchmark --idle-seconds 60`.

## Shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘K | Jump to a chat or channel |
| ⌘F / ⇧⌘F | Search local messages in this workspace / all workspaces |
| ⌥⌘↓ / ⌥⌘↑ | Next / previous unread conversation |
| ⇧⌘R | Mark the current conversation read |
| ⌘R | Refresh the current workspace |
| ⌘1 – ⌘9 | Switch workspaces |
| ⇧⌘I | Simulate a message in the other demo account |

[Report a security issue privately](SECURITY.md) · [MIT](LICENSE) © 2026 Hannes Schneidermayer

teams-lite is an independent project. Microsoft does not sponsor or endorse it. Microsoft and Microsoft Teams are trademarks of the Microsoft group of companies.
