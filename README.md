# <img src="docs/assets/icon.png" width="52" align="center" alt=""> teams-lite

Native macOS client for Teams chat, channels, calendar and mail across [work accounts](docs/INTEGRATION.md). Calls open in Microsoft Teams.

[Download teams-lite 0.2 for macOS](https://github.com/schneidermayer/teams-lite/releases/download/v0.2/teams-lite-0.2-macOS.zip) · Apple silicon and Intel · macOS 14 or later

![Cedar channel with an unread message from Harbor](docs/assets/demo-window.png)

| Direct messages | Calendar | Mail |
| --- | --- | --- |
| [![Direct messages](docs/assets/direct.png)](docs/assets/direct.png) | [![Calendar](docs/assets/calendar.png)](docs/assets/calendar.png) | [![Mail](docs/assets/mail.png)](docs/assets/mail.png) |

## Performance

![One vs two accounts. Physical footprint 75.8 vs 78.7 MiB, p95 chat switch 41.3 vs 53.6 ms, local search 5.2 vs 10.1 ms.](docs/assets/performance.svg)

With one and two accounts, the first chat layout took 174 and 176 ms respectively. Idle CPU averaged 0.02% over 10 seconds in both cases.

Medians of three offline runs at `83e7145` on an M3 Max (96 GB, macOS 27.2.1). Each process loaded 24 chats and 2,880 messages per account and measured 100 warm switches. Layout includes a 20 ms wait and excludes process startup and network time.

```sh
swift run -c release teams-lite --benchmark --idle-seconds 10
```

## Build from source

Swift 6+, no package dependencies.

```sh
swift test
swift run teams-lite --demo
./scripts/install-app.sh
```

`swift run teams-lite` opens Cedar and Harbor offline, with or without `--demo`. The installer launches `~/Applications/teams-lite.app` and restores connected accounts.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘E or ⌘F | Search loaded data |
| ⇧⌘F | Search across accounts |
| ⌘K | Jump to a chat or channel |
| ⌥⌘1–5 | Activity, Recent, Calendar, Mail, Calls |
| ⌥⌘6–9 | Direct, Groups, Meetings, Channels |
| ⌘1–9 | Switch accounts |
| ⌥⌘↓ or ⌥⌘↑ | Next or previous unread chat |
| ⇧⌘R | Mark chat read locally |
| ⌘R | Refresh the current view |

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE) © 2026 Hannes Schneidermayer

teams-lite is independent of Microsoft. Microsoft Teams is a trademark of the Microsoft group of companies.
