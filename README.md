# teams-lite

Native macOS client for Teams chat, channels, calendar and mail. Audio and video calls open in Microsoft Teams. Requires macOS 14+ and Swift 6+. No package dependencies.

![Offline demo](docs/assets/demo-window.png)

## Run

```sh
swift test
swift run teams-lite --demo
./scripts/install-app.sh
```

Both Swift launch commands, with or without `--demo`, open the offline Cedar and Harbor workspaces. The installed app in `~/Applications` restores [connected accounts](docs/INTEGRATION.md) from disk. Press ⌘R to refresh chats. Open Channels, Calendar or Mail to load that section.

Type `@` in a message and choose a person with Return or Tab. Activity lists mentions of you in loaded conversations. Select a reaction to add or remove it.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘E or ⌘F | Search loaded chats, people, messages, mail and meetings |
| ⇧⌘F | Search across accounts |
| ⌘K | Jump to a chat or channel |
| ⌥⌘1–5 | Activity, Recent, Calendar, Mail, Calls |
| ⌥⌘6–9 | Direct, Groups, Meetings, Channels |
| ⌘1–9 | Switch accounts |
| ⌥⌘↓ or ⌥⌘↑ | Next or previous unread conversation |
| ⇧⌘R | Mark the current chat read locally |
| ⌘R | Refresh the current view |

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE) © 2026 Hannes Schneidermayer

teams-lite is independent of Microsoft. Microsoft Teams is a trademark of the Microsoft group of companies.
