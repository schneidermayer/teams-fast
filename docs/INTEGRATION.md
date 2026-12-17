# Work accounts

In the [installed app](../README.md), choose **Accounts → Connect Work Account (Preview)**. Sign in separately for each organization. For a guest account, enter its tenant ID or domain under **Sign-in settings**. Uncheck **Allow sending, reactions, and editing** for read-only access.

- **Recent** starts from local data. Press ⌘R for updates. Once refreshed, teams-lite checks for updates when you return if the last refresh was over a minute ago. Use the refresh button in **Channels** to rediscover teams. Channels use their team’s picture or initials.
- **Calendar** loads events around the displayed dates. Invitations and RSVPs can notify attendees.
- **Mail** loads one folder at a time. Selecting unread mail marks it read when editing is enabled. Check recipients before sending.
- **Calls** opens [Microsoft Teams](https://learn.microsoft.com/en-us/microsoftteams/platform/concepts/build-and-test/deep-link-workflow) after confirmation. Check the account in Teams before joining.

Search uses loaded data. Keychain holds credentials. Account settings, drafts, messages, calendar and mail are stored under `~/Library/Application Support/teams-lite`. Removing the account deletes its local data.

## Keychain

The installer reuses the app’s signing identity. After switching from an ad-hoc build, choose [Always Allow](https://support.apple.com/guide/mac-help/kychn002/mac) for teams-lite in the macOS prompt to remember access. To change the signing certificate, set `TEAMS_LITE_SIGNING_IDENTITY` when installing.

## Permissions

The default sign-in uses the Teams desktop public client and an unofficial native chat protocol. Other features use the account’s existing [delegated Graph grants](https://learn.microsoft.com/en-us/entra/identity-platform/scopes-oidc#the-default-scope). Tenant restrictions apply. Missing directory access can limit names, photos and @mentions.

For a [custom Entra registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration), set the desktop redirect to `teamslite://auth/callback`. Enter the public client ID under **Sign-in settings** or set `TEAMS_LITE_ENTRA_CLIENT_ID` when installing. Reconnect to request additional permissions. Never embed a client secret.

| Feature | Delegated Graph access | Additional write access |
| --- | --- | --- |
| Sign-in, names and [photos](https://learn.microsoft.com/en-us/graph/api/profilephoto-get?view=graph-rest-1.0) | `offline_access`, `User.Read`, `User.ReadBasic.All` | |
| Chats | `Chat.Read` | `ChatMessage.Send` |
| Channels | `Team.ReadBasic.All`, `Channel.ReadBasic.All`, `ChannelMessage.Read.All` | `ChannelMessage.Send`, [`ChannelMember.Read.All`](https://learn.microsoft.com/en-us/graph/api/channel-list-members?view=graph-rest-1.0) for the mention picker |
| Calendar | `Calendars.Read` | `Calendars.ReadWrite` |
| Mail | `Mail.Read` | `Mail.ReadWrite`, `Mail.Send` |
