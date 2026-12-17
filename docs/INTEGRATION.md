# Work accounts

In the [installed app](../README.md), choose **Accounts → Connect Work Account (Preview)** for each organization. Guests can enter a tenant ID or domain under **Sign-in settings**. For read-only access, uncheck **Allow sending, reactions, and editing**.

- **Recent** opens cached chats. Press ⌘R to refresh. On return, chats refresh if the last refresh was at least a minute ago. Refresh **Channels** to rediscover teams.
- **Calendar** invitations and RSVPs can notify attendees.
- **Mail** marks opened messages as read when editing is enabled.
- **Calls** opens Microsoft Teams after confirmation. Verify the account before joining.

Keychain stores credentials. Settings, drafts, messages, calendar and mail live in `~/Library/Application Support/teams-lite`. Removing an account deletes its local data.

The installer reuses the app’s signing identity for Keychain access. Override it with `TEAMS_LITE_SIGNING_IDENTITY`.

## Permissions

Default sign-in uses the Teams desktop public client, an unofficial chat protocol and existing [Graph permissions](https://learn.microsoft.com/en-us/entra/identity-platform/scopes-oidc#the-default-scope). Tenant policies can limit names, photos and mentions.

For a [custom Entra registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration), use `teamslite://auth/callback` as the desktop redirect. Enter the public client ID in **Sign-in settings** or set `TEAMS_LITE_ENTRA_CLIENT_ID` during installation. Never embed a client secret. Reconnect after changing permissions.

| Feature | Delegated Graph access | With editing enabled |
| --- | --- | --- |
| Sign-in and profiles | `offline_access`, `User.Read`, `User.ReadBasic.All` | |
| Chats | `Chat.Read` | `ChatMessage.Send` |
| Channels | `Team.ReadBasic.All`, `Channel.ReadBasic.All`, `ChannelMessage.Read.All` | `ChannelMessage.Send`, `ChannelMember.Read.All` for mentions |
| Calendar | `Calendars.Read` | `Calendars.ReadWrite` |
| Mail | `Mail.Read` | `Mail.ReadWrite`, `Mail.Send` |
