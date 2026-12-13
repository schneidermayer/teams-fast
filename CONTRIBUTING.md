# Contributing to Twinfinch

Thanks for helping people keep their work accounts separate. You can review a design, write a test or implement a small piece of the app. No live sign-in is needed.

## Pick a starting point

| Area | A useful first contribution | How to check it |
| --- | --- | --- |
| Design | Sketch the account switcher and composer with long, similar account names. | Can someone tell who will send a message without relying on color? |
| Demo data | Give Cedar and Harbor a chat with the same ID and different messages. | The two histories and drafts stay separate. |
| Keyboard access | Describe focus and VoiceOver behavior for ⌘1 and ⌘2. | Switching works with the keyboard alone and announces the destination. |
| Tests | Deliver a late reply from Cedar while Harbor is selected. | Only Cedar updates. Harbor keeps focus and its own draft. |

Read the [implementation handoff](docs/HANDOFF.md) for the first milestone. Check [open issues](https://github.com/schneidermayer/twinfinch/issues) to avoid overlapping work. A small correction can go straight to a pull request. For a larger change, describe the user problem in an issue first so we can agree on the approach.

## Send a change

1. Fork the repo, clone your fork and create a topic branch from `main`.
2. Keep the change focused. Use invented fixtures for screenshots and tests. Include the relevant build or test command once code exists.
3. Open a pull request explaining what changed, how to try it, what you verified and what remains untested. For an interface change, include a demo screenshot or describe the keyboard flow.

Please keep work messages, identifiers, private links, logs and credentials out of GitHub. Use [private reporting](SECURITY.md) for security issues.

Submit only work you have the right to share under the [MIT license](LICENSE). For third-party material, identify the source, revision, files and license, and preserve the required notices. Discuss new dependencies or service access in the pull request. [Integration notes](docs/INTEGRATION.md) explain the concerns specific to this project.
