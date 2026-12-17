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

- Right-click a chat to add it to **Favorites** in this account’s local cache. **Drafts** filters the current chat list to unsent messages.
- Filter groups by participant name or open the people icon in a group to search its loaded roster.
- **Shared** finds file names, links and image references in loaded messages. Jump to the message or open supported work chats in Microsoft Teams to view the original.
- **Read all** marks one account’s chats and channels as read. In Mail, it covers loaded messages in the current folder.
- Hover over a message for five quick reactions. Use the smiley to search for more emoji or click your reaction to remove it.
- **Status** in the top bar lets you set your Teams availability for one hour or reset it.
- **Keep green** requests Available for the selected account while the app runs. [Permissions and status priority](docs/INTEGRATION.md)
- Closing the window keeps the app running. Click the Dock icon or press ⌘N to reopen it. Use ⌘Q to quit.

## Performance

Measured side-by-side on an Apple M3 Max (macOS 27.2.1), full app process tree at idle and during a 10 s UI reflow stress test (120 continuous window resize steps via `./scripts/stress-benchmark.py`):

| Metric | teams-fast | Microsoft Teams 26304.1206 | Difference |
| --- | --- | --- | --- |
| Memory footprint (idle) | **71.0 MiB** (1 process) | 2,294.4 MiB (14 processes) | **96.9% less** |
| Memory peak (10 s stress) | **311.0 MiB** | 2,387.0 MiB | **87.0% less** |
| CPU (idle / 10 s stress) | **0.0% / 35.8%** (peak 44.3%) | 1.25% / 88.0% (peak 225.4%) | **2.5× less stress CPU** |
| Direct Metal GPU (10 s stress) | **0 ms** | 603.6 ms | **0 ms direct GPU** |
| Startup (launch → window) | **565 ms** | 1,823 ms | **3.2× faster** |
| Disk space (app bundle) | **9.2 MiB** | 658.0 MiB | **98.6% less** |

![teams-fast vs Microsoft Teams idle and stress footprint, startup, and disk usage](docs/assets/performance.svg)

Offline benchmark (`swift run -c release teams-fast --benchmark --idle-seconds 10`, 24 chats and 2,880 messages per account): 1 vs 2 accounts use **61.6 vs 66.9 MiB**, launch to offscreen layout in **260 vs 259 ms**, switch chats in **31.5 / 40.6 ms** (median / p95), and search locally in **0.76 ms**.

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
