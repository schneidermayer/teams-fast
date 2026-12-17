# Microsoft Teams and Graph preview

Use the [offline demo](../README.md) for development and benchmarks. Live use requires tenant authorization; legal and tenant clearance for production remains open.

## Connect a work or school account

1. Open **Accounts → Connect Work Account (Preview)**. The default sign-in profile uses the public Microsoft Teams desktop application ID and its native-client redirect.
2. Enter a workspace name and optionally your work email. Channels, calendar, mail, and write access are selected by default. Clear **Allow sending, reactions, and editing** for a read-only workspace.
3. Select **Sign in with Microsoft Teams**. Repeat the flow for each organization.
4. For a guest organization, enter its tenant ID or domain in **Sign-in settings**. A custom Entra client ID switches back to the `teamslite://auth/callback` registration flow.

Leaving the tenant blank uses the [`organizations` authority](https://learn.microsoft.com/en-us/entra/identity-platform/msal-client-application-configuration#authority). Native Teams sign-in takes the user and organization from the access token's `oid`, `name`, and `tid` claims; it does not call Graph `/me`. Each account uses its own organization ID for token refresh. Custom Graph registrations retain the `/me` profile request and `/organization` fallback if their token has no tenant claim.

The Teams profile requests `offline_access` and `https://api.spaces.skype.com/.default`. teams-lite exchanges that AAD token at `POST https://teams.microsoft.com/api/authsvc/v1.0/authz`, then uses the returned `regionGtms.chatService` and `tokens.skypeToken` for `/v1/users/ME/conversations` and message history. Pagination is restricted to HTTPS Teams/Skype hosts so an arbitrary link cannot receive account tokens. This follows the resource selected by Microsoft rather than requesting Graph `Chat.Read`, which the Teams desktop app is not preauthorized to use (AADSTS65002).

The embedded sign-in window intercepts the HTTPS `common/oauth2/nativeclient` redirect before it is loaded. The callback is validated against the exact redirect and PKCE state. Tenant policy, Conditional Access, device compliance, and broker requirements still apply; using the Teams application identity does not bypass them.

## Using a connected workspace

Existing native accounts from the read-only preview pick up the new defaults on launch. Press **⌘R** to refresh their cached conversations, discover channels, and load calendar and mail. Saved choices from the new sign-in sheet and existing custom Graph account permissions are preserved.

- In **Chat**, use **Groups** or **Channels** to find an existing conversation. Open it to load history. Use **Load older messages** for earlier pages. The **+** on a message adds a reaction. Select your reaction again to remove it. Channel posts also support threaded replies.
- **Calendar** lets you view meetings, respond to invitations, create events and delete them. Sending an RSVP or creating a meeting with attendees can notify other people.
- **Mail** loads the selected folder's latest 50 messages. Selecting an unread message marks it read when editing is enabled. Check the displayed recipients before sending, especially with **Reply All** and mailbox aliases.

The app starts offline and has no background polling. Connecting, refreshing, opening uncached content, changing calendar dates and taking actions can contact Microsoft. Local search covers loaded messages. Keychain stores the primary credentials. Account metadata, drafts, chats, calendar events and mail are cached under `~/Library/Application Support/teams-lite`. Remove a workspace from **Accounts** to delete its local data.

## Resource access and permissions

The native chat protocol is unofficial. Its sending and reaction requests are covered by simulated responses in the test suite. Calendar, mail and additional channel discovery use a separate Graph access token requested with [`https://graph.microsoft.com/.default`](https://learn.microsoft.com/en-us/entra/identity-platform/scopes-oidc#the-default-scope) using the signed-in account's [refresh token](https://learn.microsoft.com/en-us/entra/identity-platform/refresh-tokens). The Graph token stays in memory. The native chat token stays with Teams. The switches enable features within the organization's existing permissions.

If access is denied, check the error in the affected section. Native chat remains usable if Graph access is denied. A custom Graph registration can request the following delegated permissions explicitly. Reconnect a custom workspace to request additional permissions. Depending on tenant policy, an administrator may need to grant consent.

| Feature | Read access | Write access |
| --- | --- | --- |
| Sign-in and profile | `offline_access`, `User.Read` | |
| Direct and group chats | `Chat.Read` | `ChatMessage.Send` for messages and [reactions](https://learn.microsoft.com/en-us/graph/api/chatmessage-setreaction?view=graph-rest-1.0) |
| Channels | `Team.ReadBasic.All`, `Channel.ReadBasic.All`, [`ChannelMessage.Read.All`](https://learn.microsoft.com/en-us/graph/api/channel-list-messages?view=graph-rest-1.0) | `ChannelMessage.Send` for posts, replies and reactions |
| Calendar | `Calendars.Read` | `Calendars.ReadWrite` |
| Mail | `Mail.Read` | `Mail.ReadWrite` for changes, `Mail.Send` for sending |

A pasted delegated Graph token is checked against Graph `/me`. It must already have the required permissions and must be replaced when it expires.

## Configure a build

The default requires no teams-lite app registration: it uses the Microsoft Teams desktop public client ID `1fec8e78-bce4-4aaf-ab1b-5451cc387264`. This identifier is public metadata, not a secret. No client secret is embedded.

For a custom registration, use an authorized [Entra desktop registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration) with the public client redirect URI `teamslite://auth/callback`. Select **Accounts in any organizational directory** for automatic organization selection. The [client ID and callback](https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-auth-code-flow#request-an-authorization-code) must belong to the same registration.

To preconfigure a custom client ID in the installed app, pass its public Application (client) ID to the installer. Never supply a client secret.

```sh
TEAMS_LITE_ENTRA_CLIENT_ID="<application-client-id>" ./scripts/install-app.sh
```

The installer stores that ID in the app bundle. Without it, the app defaults to the Microsoft Teams desktop identity. The tenant and workspace label apply only to the account being connected.

## Before distribution

- Review the tenant agreement, [Online Services terms](https://www.microsoft.com/licensing/terms/product/ForOnlineServices/All), and [API terms](https://learn.microsoft.com/en-us/legal/microsoft-apis/terms-of-use) with counsel.
- Review [identity terms](https://learn.microsoft.com/en-us/legal/microsoft-identity-platform/terms-of-use), privacy, consent, revocation, retention, and [branding](https://learn.microsoft.com/en-us/legal/intellectualproperty/trademarks).
- Check [Teams polling requirements](https://learn.microsoft.com/en-us/graph/api/resources/teams-api-overview?view=graph-rest-1.0#polling-requirements) and [throttling](https://learn.microsoft.com/en-us/graph/throttling) before changing refresh behavior.
