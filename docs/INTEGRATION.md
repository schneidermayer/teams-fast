# Work accounts

Choose **Accounts → Connect Work Account (Preview)** for each organization. Guests can set a tenant ID or domain under **Sign-in settings**. For read-only access, turn off **Allow sending, reactions, and editing**.

- **Chat** opens cached conversations. Press ⌘R to refresh. Refresh **Channels** to discover teams.
- **Read all** clears chats and channels locally. Explicit [chat reads](https://learn.microsoft.com/en-us/graph/api/chat-markchatreadforuser?view=graph-rest-1.0) sync where permitted. Mail has a separate action for loaded messages in the current folder.
- **Online status** loads for direct chats when the selected account opens cached chats. Default Teams sign-in requests the same Teams presence resource (`PresenceRW`) as Microsoft Teams. If a custom client is denied access, open **Status → Connect online status** and sign in to the same organization and account with an approved Entra desktop app with delegated `User.Read` and `Presence.Read.All`. This separate read-only connection lasts until you quit or remove the account. With a custom client, enable **Show online status** when connecting.
- **Status** sets your Teams availability across devices, even if you quit. Select **Reset status** to clear it early. You need an active Teams session or Keep green to appear online. With a custom client, enable **Allow status changes and Keep green** when connecting.
- **Keep green** requests [Available](https://learn.microsoft.com/en-us/graph/manage-presence-state) while the app runs. Manual status, Busy and Do not disturb take priority. Switching accounts keeps it running. Turn it off to clear the session or quit and let it expire within five minutes.
- **Calendar** invitations and RSVPs can notify attendees. **Mail** marks opened messages read when editing is enabled. Check the active Teams account before joining a call.

Keychain stores credentials. Removing an account deletes its local data in `~/Library/Application Support/teams-fast`. The installer reuses the app’s signing identity unless you set `TEAMS_FAST_SIGNING_IDENTITY`.

## Permissions

Default sign-in uses the Teams desktop public client and request (`offline_access https://api.spaces.skype.com/.default`) with an unofficial chat protocol. It uses the same [Graph `.default`](https://learn.microsoft.com/en-us/entra/identity-platform/scopes-oidc#the-default-scope) and Teams presence `https://presence.teams.microsoft.com/.default` tokens as Teams desktop. Your organization may restrict features.

For a [custom Entra app](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration), register `teamslite://auth/callback` as the desktop redirect. Enter the public client ID under **Sign-in settings** or set `TEAMS_FAST_ENTRA_CLIENT_ID` during installation. Reconnect after permission changes.

| Feature | Delegated Graph access | With editing enabled |
| --- | --- | --- |
| Sign-in and profiles | `offline_access`, `User.Read`, `User.ReadBasic.All` | |
| Chats | `Chat.Read` | `ChatMessage.Send`, optional `Chat.ReadWrite` for read sync |
| [Online status](https://learn.microsoft.com/en-us/graph/api/cloudcommunications-getpresencesbyuserid?view=graph-rest-1.0) | Optional `Presence.Read.All` (default sign-in uses Teams `PresenceRW`) | Optional `Presence.Read` (self only) and [`Presence.ReadWrite`](https://learn.microsoft.com/en-us/graph/api/presence-setpresence?view=graph-rest-1.0) for status changes and Keep green |
| Channels | `Team.ReadBasic.All`, `Channel.ReadBasic.All`, `ChannelMessage.Read.All` | `ChannelMessage.Send`, `ChannelMember.Read.All` for mentions |
| Calendar | `Calendars.Read` | `Calendars.ReadWrite` |
| Mail | `Mail.Read` | `Mail.ReadWrite`, `Mail.Send` |
