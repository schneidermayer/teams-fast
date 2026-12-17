# teams-lite

Lightweight native macOS client for Microsoft Teams chat, calendar, and company mail, with an offline two-account demo and an optional [Microsoft Teams and Graph preview](docs/INTEGRATION.md). Cedar and Harbor keep isolated chats, drafts, calendar events, company mail, unread counts, search results, and reading positions even when IDs collide.

**AI-assisted pull requests and contributions from coding agents are welcome.** [Contribute](CONTRIBUTING.md) a fix, test, or design improvement using the offline demo — no Microsoft account required.

![teams-lite offline demo](docs/assets/demo-window.png)

## Run

Requires macOS 14+ and Swift 6+. Zero third-party packages.

```sh
swift test
swift run teams-lite --demo
```

Launching without `--demo` also restores previously connected accounts from local storage. Both launch modes start offline. Press `⌘R` in a connected workspace to refresh your chats, channels, calendar, and mail. You can send messages, reply to channel posts, add reactions, manage meetings, and send mail where your organization allows it.

To build and install into `~/Applications`:

```sh
./scripts/install-app.sh
```

To run the isolated-process release benchmark:

```sh
swift run -c release teams-lite --benchmark --idle-seconds 60
```

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘K` | Jump to a chat or channel |
| `⌘F` / `⇧⌘F` | Search local messages and company mail in this workspace / all workspaces |
| `⌥⌘1` – `⌥⌘4` | Switch between Activity, Chat, Calendar, and Mail |
| `⌥⌘↓` / `⌥⌘↑` | Next / previous unread conversation |
| `⇧⌘R` | Mark the current conversation read |
| `⌘R` | Refresh the current workspace |
| `⌘1` – `⌘9` | Switch account workspaces |
| `⇧⌘I` | Simulate an incoming message in the other demo account |

[Report a security issue privately](SECURITY.md) · [MIT](LICENSE) © 2026 Hannes Schneidermayer

teams-lite is an independent project. Microsoft does not sponsor or endorse it. Microsoft and Microsoft Teams are trademarks of the Microsoft group of companies.
