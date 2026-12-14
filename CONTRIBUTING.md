# Contributing to teams-lite

Help us make everyday team chat fast and comfortable on a Mac. Human contributors, designers, and AI-assisted or coding-agent pull requests are all welcome and encouraged. You can review a design, write a test, or implement a feature — no live sign-in is needed.

## Pick a starting point

| Area | A useful first contribution | How to check it |
| --- | --- | --- |
| Design | Sketch a compact sidebar for direct chats, group chats and channels. | Long names and unread counts remain legible at larger text sizes. |
| Demo data | Give Cedar and Harbor a chat with the same ID and different messages. | The two histories and drafts stay separate. |
| Keyboard access | Describe the ⌘K flow from a search result to a reply. | VoiceOver announces the destination and Escape returns focus to the previous view. |
| Performance | Create a repeatable sample of long threads with invented text. | Rerunning the fixture produces the same messages and ordering. |
| Tests | Deliver a late reply from Cedar while Harbor is selected. | Only Cedar updates. Harbor keeps focus and its own draft. |

Read the [implementation handoff](docs/HANDOFF.md) for the first milestone. Check [open issues](https://github.com/schneidermayer/teams-lite/issues) to avoid overlapping work. A small correction can go straight to a pull request. For a larger change, describe the user problem in an issue first so we can agree on the approach.

## AI-assisted & agent contributions

AI-assisted pull requests and autonomous coding-agent contributions are explicitly encouraged. Every PR is reviewed on merit, not on how it was drafted.

To make agent-driven PRs fast to review and merge:
- Read [`AGENTS.md`](AGENTS.md) first for project invariants (offline two-account demo by default, strict per-account isolation, zero third-party Swift package dependencies).
- Run `swift test` and confirm all suites pass before opening the PR.
- For UI changes, regenerate a fictional screenshot with `swift run teams-lite --snapshot docs/assets/demo-window.png` and verify it visually.
- Keep diffs focused, idiomatic, and backed by tests using fictional data only.

## Send a change

1. Fork the repo, clone your fork and create a topic branch from `main`.
2. Keep the change focused. Use invented fixtures for screenshots and tests. Run `swift test` and include the verification output in the pull request.
3. Open a pull request explaining what changed, how to try it, what you verified and what remains untested. For an interface change, include a demo screenshot or describe the keyboard flow.

Please keep work messages, identifiers, private links, logs and credentials out of GitHub. Use [private reporting](SECURITY.md) for security issues.

Submit only work you have the right to share under the [MIT license](LICENSE). For third-party material, identify the source, revision, files and license, and preserve the required notices. Discuss new dependencies or service access in the pull request. [Integration notes](docs/INTEGRATION.md) explain the concerns specific to this project.
