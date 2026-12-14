# Implementation handoff

Build a fast, lightweight macOS chat app intended to work with Microsoft Teams. Prioritize time to first conversation, responsive scrolling and low idle CPU and memory use. The window should work well with a single account. The demo includes a second workspace to test isolation and routing.

## First milestone

Open a direct chat, find a channel with ⌘K, read a thread and reply locally. Keep a draft in the first chat while doing this. Then switch accounts, receive a simulated message and return to the correct conversation. Use invented data throughout. The demo must work offline without sign-in or credentials.

## First pull request

Create a Swift package with a macOS executable named `teams-lite`, a testable `TeamsLiteCore` target and a test target. Use SwiftUI for the window and AppKit where Mac focus or window behavior needs it. Choose and document the minimum macOS and Swift versions in the README. Keep this slice buildable with the standard toolchain.

Proposed layout once implementation starts

```text
Package.swift
Sources/
  TeamsLite/            App entry point, window, keyboard commands and views
  TeamsLiteCore/        Account state, events, routing and an in-memory demo service
Tests/
  TeamsLiteCoreTests/   Account isolation, routing and lifecycle tests
```

1. **Seed an offline inbox.** Include a direct chat, a group chat and a channel with a reply thread. Write a failing isolation test. Seed Cedar and Harbor with distinct users in the same fictional tenant, both with a chat called `general` and a message called `m1`. Give the messages visibly different text. Repeat with different tenants.
2. **Implement one workspace per account.** An app coordinator owns a selected account ID and a map of long-lived workspaces. Each workspace owns its conversations, selected chat, draft per chat, scroll anchor, unread state and pending sends. Bind the view to the selected workspace. A switch should require no reload.
3. **Build the window.** Show chats and channels in a sidebar, a timeline with thread replies and a composer with an explicit sender label. Let ⌘K filter local conversations by name, Return open a result and Escape restore focus. Show account names and unread counts. Support ⌘1 and ⌘2, a clickable picker and VoiceOver labels. Keep selection stable when counts change.
4. **Exercise both sessions.** Add a deterministic demo action that injects a message into the other account. Display a clickable in-app alert labeled with the account. Route the click to that exact chat. A local send must append only to the intended demo conversation. Preserve the draft on simulated failure.
5. **Establish the baseline.** Time the first rendered chat and repeated chat switches on a release build using the same offline fixture. Record idle CPU and memory. Include the dataset size and machine details with the results.
6. **Make it reproducible.** Document and verify the commands below, add a screenshot with invented content, and link the test cases in the pull request.

```sh
swift test
swift run teams-lite --demo
```

These are the acceptance commands for the first pull request. The package does not exist yet. Launching without arguments should also stay offline.

## Data boundary

Use an opaque local account ID. A later sign-in adapter should associate it with the verified user and tenant. A display name, email or tenant alone is insufficient. Every event and command carries the account ID and session generation. Key a conversation by account and chat, and a message by account, chat and message.

Define a small asynchronous service interface for listing conversations, reading a page or thread, sending a reply and consuming an event stream. Inject one service per workspace. Keep UI updates on the main actor. Capture the full destination **before** starting an asynchronous operation. Never read the current selection on completion to decide where the result belongs.

A sign-out invalidates the session generation, cancels work and clears that account's state. An event from the previous generation must be harmless even if the same user signs back in. Only a visible, focused conversation can advance its read position. Deduplicate events within their account and chat.

## Tests that protect the user

| Exercise | Expected result |
| --- | --- |
| Use ⌘K to open a channel and reply in a thread | The reply appears under its parent. The draft in the previous conversation survives. |
| Type in Cedar, switch to Harbor and back | Selected chat, text and scroll position survive. No text crosses accounts. |
| Start a send in Cedar, switch immediately, then finish the send | The reply appears once in Cedar. A failure restores Cedar's draft without overwriting newer edits. |
| Inject two copies of an event while the other account has focus | One unread item and one alert. The hidden conversation stays unread. |
| Click an alert with a chat ID shared by both accounts | The named account and exact conversation open. |
| Remove Cedar while a load is pending, then deliver that result and an old alert | Cedar stays removed. Neither action falls through to Harbor. |
| Make Cedar unavailable | Harbor keeps working. Reconnecting Cedar preserves Harbor's state. |

## After the first window works

- Add local message search, reactions and keyboard navigation between unread conversations. Check that long threads scroll smoothly and new messages preserve the reading position.
- Measure a release build on Apple silicon with identical offline fixtures. Record the commit, OS, hardware, fixture size and run count. Compare one and two sessions. Report whole-process-tree physical footprint and CPU over 60 idle seconds, and median and p95 time from shortcut to displayed conversation over 100 warm switches. Initial targets are under 200 MB with both accounts and p95 below 50 ms for warm switching. Publish measured values separately from goals.
- Add a local per-account cache only when retention, deletion and isolation are tested. Keep sign-in secrets in the platform credential store. Route native notification clicks through the same tested destination type.
- Evaluate a Rust library behind the service interface via UniFFI if it earns its build cost. Keep the first demo independent of a particular transport. [Drift's backend boundary](https://github.com/domknez/drift/blob/eb807139b2aa8be8cb0923b674dd604f7c6285db/src/backend.rs) is a useful reference. No upstream code has been imported.
- Resolve [live integration questions](INTEGRATION.md) before connecting an account. Start with read-only chat access in a permitted test environment. Keep the two-account demo as a permanent regression suite.

Leave native calling, calendar, file uploads, AI summaries and a notification relay outside the first milestone. A later meeting action can hand off to a browser with the intended account clearly indicated.
