# Twinfinch

**Two work accounts. One Mac window.**

Twinfinch is a lightweight, keyboard-first chat app in development for macOS. The goal is to work with Microsoft Teams so you can switch accounts without losing your place or replying from the wrong one.

**Status — planning.** This repository contains the design and contributor guides. There is no app to download or build yet. The first milestone uses fictional conversations and runs entirely offline.

## The first minute

1. Open a chat in Cedar and start typing a reply.
2. Press **⌘2** to switch to Harbor. The account name beside the composer changes. Your Cedar draft stays in Cedar.
3. Open a Cedar notification. Twinfinch returns to the right account, conversation and draft.

Both accounts should receive updates independently. Reading one inbox should leave the other untouched. Meetings can open in the browser so chat stays lightweight.

## Build it with us

We welcome first-time contributors, designers and people who use more than one work account. You can help without a Microsoft account.

- [Start the first implementation](docs/HANDOFF.md) with a small native Mac window and two simulated inboxes.
- [Pick a contribution](CONTRIBUTING.md) or [suggest a workflow](https://github.com/schneidermayer/twinfinch/issues/new). Please use fictional examples.
- [Review the service integration questions](docs/INTEGRATION.md) before proposing live sign-in.
- [Report a security issue privately](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Hannes Schneidermayer.

Twinfinch is an independent project. Microsoft does not sponsor or endorse it. Microsoft and Microsoft Teams are trademarks of the Microsoft group of companies.
