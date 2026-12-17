# <img src="docs/assets/icon.png" width="52" align="center" alt=""> teams-lite

Native macOS client for Teams chat, channels, calendar and mail across [work accounts](docs/INTEGRATION.md). Calls open in Microsoft Teams.

[Download 0.2](https://github.com/schneidermayer/teams-lite/releases/download/v0.2/teams-lite-0.2-macOS.zip) · Apple silicon and Intel · macOS 14+

![Channel threads, reactions and account status](docs/assets/demo-window.png)

| Direct messages | Calendar | Mail |
| --- | --- | --- |
| [![Direct messages](docs/assets/direct.png)](docs/assets/direct.png) | [![Calendar](docs/assets/calendar.png)](docs/assets/calendar.png) | [![Mail](docs/assets/mail.png)](docs/assets/mail.png) |

## Build and run

Swift 6+, no package dependencies. Run Cedar and Harbor offline with or without `--demo`. The installer launches `~/Applications/teams-lite.app` and restores connected accounts.

```sh
swift test
swift run teams-lite --demo
./scripts/install-app.sh
```

- **Read all** marks one account’s chats and channels as read. In Mail, it covers loaded messages in the current folder.
- Hover over a message for five quick reactions. Use the smiley to search for more emoji or click your reaction to remove it.
- **Keep green** requests Available for the selected account while the app runs. [Permissions and status priority](docs/INTEGRATION.md)
- Closing the window keeps the app running. Click the Dock icon or press ⌘N to reopen it. Use ⌘Q to quit.

## Performance

![One vs two accounts. Startup 260 vs 259 ms, memory 61.6 vs 66.9 MiB, idle CPU 0.01% each, p95 chat switch 40.6 vs 44.1 ms, search 0.76 vs 1.52 ms.](docs/assets/performance.svg)

**Disk usage** · teams-lite (arm64) 9.0 MiB · Microsoft Teams 26304.1206.5384.1209 658.0 MiB (`du -sk`, app bundles only).

Five offline release runs on an M3 Max (96 GB, macOS 27.2.1). The chart shows medians for 24 chats and 2,880 messages per account, 100 switches, a search for `isolated workspace` (60 results) and 10 seconds idle. Startup runs from process launch through offscreen layout, including a 20 ms wait. GPU usage was not measured.

Memory varied from 61.3–78.6 MiB with one account and 66.5–67.2 MiB with two.

```sh
swift run -c release teams-lite --benchmark --idle-seconds 10
```

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘E or ⌘F / ⇧⌘F | Search loaded data in one / all accounts |
| ⌘K | Jump to a chat or channel |
| ⌥⌘1–5 | Activity, Chat, Calendar, Mail, Calls |
| ⌥⌘6–9 | Direct, Groups, Meetings, Channels |
| ⌘1–9 | Switch accounts |
| ⌥⌘↓ / ⌥⌘↑ | Next / previous unread chat |
| ⇧⌘R / ⌥⇧⌘R | Mark the current conversation / all chats and channels read |
| ⌘R | Refresh |

[AI-assisted pull requests are welcome](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE) © 2026 Hannes Schneidermayer

teams-lite is independent of Microsoft. Microsoft Teams is a trademark of the Microsoft group of companies.
