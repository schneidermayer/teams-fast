# <img src="docs/assets/icon.png" width="52" align="center" alt=""> teams-fast

Native macOS client for Teams chat, channels, calendar and mail across [work accounts](docs/INTEGRATION.md). Calls open in Microsoft Teams.

[Download 0.2](https://github.com/schneidermayer/teams-fast/releases/download/v0.2/teams-fast-0.2-macOS.zip) · Apple silicon and Intel · macOS 14+

![Channel threads, reactions and account status](docs/assets/demo-window.png)

| Direct messages | Calendar | Mail |
| --- | --- | --- |
| [![Direct messages](docs/assets/direct.png)](docs/assets/direct.png) | [![Calendar](docs/assets/calendar.png)](docs/assets/calendar.png) | [![Mail](docs/assets/mail.png)](docs/assets/mail.png) |

## Build and run

Swift 6+, no package dependencies. Run Cedar and Harbor offline with or without `--demo`. The installer launches `~/Applications/teams-fast.app` and restores connected accounts.

```sh
swift test
swift run teams-fast --demo
./scripts/install-app.sh
```

- **Read all** marks one account’s chats and channels as read. In Mail, it covers loaded messages in the current folder.
- Hover over a message for five quick reactions. Use the smiley to search for more emoji or click your reaction to remove it.
- **Status** in the top bar lets you set your Teams availability for one hour or reset it.
- **Keep green** requests Available for the selected account while the app runs. [Permissions and status priority](docs/INTEGRATION.md)
- Closing the window keeps the app running. Click the Dock icon or press ⌘N to reopen it. Use ⌘Q to quit.

## Performance

Five offline release runs on an Apple M3 Max (96 GB, macOS 27.2.1) with 24 chats and 2,880 messages per account, 100 chat switches, a search for `isolated workspace` (60 results), and 10 seconds idle:

| Metric | teams-fast (1 account) | teams-fast (2 accounts) | Microsoft Teams |
| --- | --- | --- | --- |
| Memory footprint | **61.6 MiB** (61.3–78.6) | **66.9 MiB** (66.5–67.2) | — |
| Idle CPU / GPU | **0.01% CPU · 0 ms GPU** | **0.01% CPU · 0 ms GPU** | — |
| Startup (launch → first layout) | **260 ms** | **259 ms** | — |
| Chat switch (median / p95) | **31.5 ms / 40.6 ms** | **35.4 ms / 44.1 ms** | — |
| Local search (60 results) | **0.76 ms** | **1.52 ms** | — |
| Disk space (app bundle) | **9.0 MiB** (**98.6% less**) | **9.0 MiB** | 658.0 MiB |

![teams-fast footprint, startup, latency, and disk usage](docs/assets/performance.svg)

Bundle sizes use `du -sk` on the installed arm64 app bundles only (Microsoft Teams 26304.1206.5384.1209). Startup includes a 20 ms wait; idle GPU reflects zero direct rendering while idle.

```sh
swift run -c release teams-fast --benchmark --idle-seconds 10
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

teams-fast is independent of Microsoft. Microsoft Teams is a trademark of the Microsoft group of companies.
