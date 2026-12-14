# teams-lite

**Fast chat. Small footprint. Native to macOS.**

teams-lite is a lightweight native macOS chat app in development for use with Microsoft Teams. Chats open quickly, long threads scroll smoothly via AppKit `NSTableView` cell reuse, reading position stays anchored when new messages arrive, and the app stays quiet when you’re away.

**Status — offline two-account demo + opt-in Microsoft Graph preview.** Launching `teams-lite` runs completely offline by default with two fictional accounts (Cedar and Harbor). An opt-in read-only Microsoft Graph adapter with zero-dependency Microsoft Entra OAuth 2.0 + PKCE sign-in (`ASWebAuthenticationSession`, `Chat.Read`, automatic refresh-token renewal in macOS Keychain, manual refresh only, zero background polling) is included behind an explicit preview sheet pending legal and tenant clearance (see [docs/INTEGRATION.md](docs/INTEGRATION.md)).

![teams-lite offline demo window](docs/assets/demo-window.png)

## Requirements

- **macOS 14.0+** (Sonoma or newer)
- **Swift 6.0+** (standard Apple toolchain, zero third-party dependencies)

## Try it locally

```sh
swift test
swift run teams-lite --demo
```

Launching without arguments (`swift run teams-lite`) also stays completely offline.

To reproduce the isolated-process release benchmark:

```sh
swift run -c release teams-lite --benchmark --idle-seconds 60
```

## What’s built

- **Per-account workspaces.** Cedar and Harbor each own their own conversations, selected chat, per-chat drafts, scroll anchors, unread counts, and pending sends. Switching accounts requires no reload.
- **Native AppKit timeline & reading-position preservation.** Flattened root + indented thread-reply rows in a reusable `NSTableView` keep memory tiny and scrolling smooth. Incoming messages never yank your viewport when you are scrolled up reading older history; a `"N new messages"` pill lets you jump back to the bottom.
- **Local message search (`⌘F` / `⇧⌘F`).** Search messages and sender names locally within the current workspace or across all workspaces (with explicit account labels), jumping directly to the matching conversation and highlighting the target message or thread reply.
- **Reactions.** Toggle emoji reactions on messages and thread replies with optimistic updates, rollback on failure, per-account isolation, and deduplicated event handling.
- **Unread keyboard navigation (`⌥⌘↓` / `⌥⌘↑`).** Step deterministically through unread conversations in sidebar order and across workspaces, plus `⇧⌘R` to mark read.
- **Quick switcher (`⌘K`).** Filter local conversations by name, open with **Return**, and restore previous focus with **Escape**.
- **Per-account local cache, persisted accounts & macOS Keychain credentials.** `FileAccountCacheStore` isolates accounts in SHA-256 hashed `0700` directories with `0600` files, enforces age/count retention policies, and deletes cached data on sign-out or account removal. `FileAccountRegistryStore` remembers connected live workspaces across launches (hydrating from local cache with zero startup network requests), while `KeychainCredentialStore` keeps access/refresh tokens strictly in the macOS Keychain and removes everything atomically on account removal.
- **Native notification routing & meeting browser handoff.** Native macOS notification clicks (when bundled as `.app`) and in-app alerts both route through the same generation-checked `Destination` type. HTTPS Teams meeting links show an explicit account-labeled browser handoff confirmation (`Open meeting in browser · Cedar`).
- **Opt-in Microsoft Graph adapter with PKCE sign-in & pagination.** `EntraOAuthClient` + `RefreshingGraphTokenProvider` implement zero-dependency RFC 7636 PKCE sign-in (`teamslite://auth/callback`), `/me` identity verification, and automatic refresh-token renewal without a client secret. `GraphChatService` supports `$expand=members` title resolution, `viewpoint` unread inference, host-validated `@odata.nextLink` message history pagination (with viewport-preserving `"Load older messages"` UI), `429` + `Retry-After` handling, multi-line HTML-to-plain-text decoding, read-only composer mode by default, and zero background polling timers.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘K` | Quick switcher (jump to chat or channel) |
| `⌘F` | Search local messages in current workspace |
| `⇧⌘F` | Search local messages across all workspaces |
| `⌥⌘↓` / `⌥⌘↑` | Next / previous unread conversation |
| `⇧⌘R` | Mark current conversation read |
| `⌘R` | Refresh current workspace manually |
| `⌘1` – `⌘9` | Switch account workspace |
| `⇧⌘I` | Demo: inject simulated incoming message in other account |

## Test coverage

41 tests across 13 suites verify isolation, routing, drafts, in-flight sends, reactions, search, unread navigation, reading position, cache retention/deletion, credentials, notifications, meeting handoff, Entra OAuth 2.0 + PKCE token refresh, history pagination, account persistence, and the mocked Microsoft Graph adapter:

- [`AccountIsolationTests.swift`](Tests/TeamsLiteCoreTests/AccountIsolationTests.swift)
- [`NavigationAndDraftTests.swift`](Tests/TeamsLiteCoreTests/NavigationAndDraftTests.swift)
- [`SendLifecycleTests.swift`](Tests/TeamsLiteCoreTests/SendLifecycleTests.swift)
- [`EventRoutingTests.swift`](Tests/TeamsLiteCoreTests/EventRoutingTests.swift)
- [`LifecycleTests.swift`](Tests/TeamsLiteCoreTests/LifecycleTests.swift)
- [`BenchmarkFixtureTests.swift`](Tests/TeamsLiteCoreTests/BenchmarkFixtureTests.swift)
- [`SearchReactionsUnreadTests.swift`](Tests/TeamsLiteCoreTests/SearchReactionsUnreadTests.swift)
- [`AccountCacheTests.swift`](Tests/TeamsLiteCoreTests/AccountCacheTests.swift)
- [`NotificationAndHandoffTests.swift`](Tests/TeamsLiteCoreTests/NotificationAndHandoffTests.swift)
- [`GraphChatServiceTests.swift`](Tests/TeamsLiteCoreTests/GraphChatServiceTests.swift)
- [`EntraOAuthTests.swift`](Tests/TeamsLiteCoreTests/EntraOAuthTests.swift)
- [`PaginationAndRegistryTests.swift`](Tests/TeamsLiteCoreTests/PaginationAndRegistryTests.swift)
- [`AppVersionTests.swift`](Tests/TeamsLiteCoreTests/AppVersionTests.swift)

## Measured offline baseline

Measured on a release build (`swift run -c release teams-lite --benchmark --idle-seconds 60`) in isolated child processes per session using `DemoFixtures.makeBenchmarkPair(conversationsPerAccount: 24, messagesPerConversation: 120)` with 100 warm switches and a 60-second idle window.

- **Commit:** `f7e480f` (working tree)
- **Machine:** Apple M3 Max, 96 GB RAM
- **OS & toolchain:** macOS 27.2.1 (Build 26B131), Swift 6.4.2

| Session | Dataset | First rendered chat | Warm switch median (100 runs) | Warm switch p95 (100 runs) | Local search (all) | Physical footprint | Idle CPU (60s) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 account (Cedar) | 24 chats, 2,880 messages | 165.78 ms | 17.98 ms | 24.89 ms | 7.67 ms | 41.6 MB | 0.04% |
| 2 accounts (Cedar + Harbor) | 48 chats, 5,760 messages | 187.13 ms | 23.27 ms | 36.99 ms | 15.18 ms | 53.4 MB | 0.04% |

**Initial targets** (from [docs/HANDOFF.md](docs/HANDOFF.md), separate from measured baseline above): under 200 MB physical footprint with both accounts, warm-switch p95 below 50 ms, and low idle CPU. All three targets are met in the measured release baseline above.

## Build it with us

We welcome first-time contributors, designers, anyone with a daily chat workflow to share, and **AI-assisted pull requests and coding-agent contributions**. You can help without a Microsoft account.

- [Read the agent guidelines](AGENTS.md) for project invariants and verification steps.
- [Read the implementation handoff](docs/HANDOFF.md) for architecture and milestones.
- [Read the Rust + UniFFI evaluation](docs/RUST_EVALUATION.md) for the backend boundary decision.
- [Pick a contribution](CONTRIBUTING.md) or [suggest a workflow](https://github.com/schneidermayer/teams-lite/issues/new). Please use fictional examples.
- [Review the service integration questions](docs/INTEGRATION.md) before proposing live sign-in.
- [Report a security issue privately](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Hannes Schneidermayer.

teams-lite is an independent project. Microsoft does not sponsor or endorse it. Microsoft and Microsoft Teams are trademarks of the Microsoft group of companies.
