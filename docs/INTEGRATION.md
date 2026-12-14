# Microsoft Graph preview

Use the [offline demo](../README.md) for development and benchmarks. Live use requires tenant authorization; legal and tenant clearance for production remains open.

## Connect a work or school test account

1. Open **Accounts → Connect Work Account (Preview)**. If the build has no client ID, **Sign-in settings** opens so you can enter the ID from your [teams-lite registration](#configure-a-build).
2. For a guest organization or a single-tenant registration, enter its tenant ID or domain in **Sign-in settings**. You can also set a workspace label or switch to **Paste Access Token** for a delegated Graph token.
3. Select **Sign in with Microsoft** to choose a work or school account. You can enter an email first to prefill the Microsoft sign-in page. The workspace uses your Microsoft display name by default.

Leaving the tenant blank uses the [`organizations` authority](https://learn.microsoft.com/en-us/entra/identity-platform/msal-client-application-configuration#authority). After Microsoft sign-in, teams-lite requests your profile and [organization ID and name](https://learn.microsoft.com/en-us/graph/api/organization-list?view=graph-rest-1.0) with `User.Read`. Each account uses its own organization ID for token refresh. If Graph cannot return the organization, the account keeps the original sign-in authority.

Sign-in uses OAuth 2.0 with PKCE and requests `offline_access`, `User.Read`, `Chat.Read`, and optionally `Calendars.Read` and `Mail.Read`. Leave write access off unless your tenant approves `ChatMessage.Send`, `Calendars.ReadWrite`, `Mail.ReadWrite`, and `Mail.Send`. Reactions are unavailable over Graph.

The app loads chats, calendar events, and mail folders (when their scopes are enabled) on connect. Use `⌘R` to refresh and **Load older messages** for chat history — there is no background polling. Tokens live in macOS Keychain; account metadata, drafts, chats, calendar events, and mail cache live under `~/Library/Application Support/teams-lite`. Remove an account from the **Accounts** menu to wipe all its local data.

## Configure a build

Use an authorized [Entra desktop registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-configuration) for teams-lite with the public client redirect URI `teamslite://auth/callback`. Select **Accounts in any organizational directory** for automatic organization selection. The [client ID and callback](https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-auth-code-flow#request-an-authorization-code) must belong to the same registration.

To preconfigure the installed app, pass its public Application (client) ID to the installer. Never supply a client secret.

```sh
TEAMS_LITE_ENTRA_CLIENT_ID="<application-client-id>" ./scripts/install-app.sh
```

The installer stores that ID in the app bundle. A client ID saved after a successful Microsoft sign-in takes precedence. The tenant and workspace label apply only to the account being connected.

## Before distribution

- Review the tenant agreement, [Online Services terms](https://www.microsoft.com/licensing/terms/product/ForOnlineServices/All), and [API terms](https://learn.microsoft.com/en-us/legal/microsoft-apis/terms-of-use) with counsel.
- Review [identity terms](https://learn.microsoft.com/en-us/legal/microsoft-identity-platform/terms-of-use), privacy, consent, revocation, retention, and [branding](https://learn.microsoft.com/en-us/legal/intellectualproperty/trademarks).
- Check [Teams polling requirements](https://learn.microsoft.com/en-us/graph/api/resources/teams-api-overview?view=graph-rest-1.0#polling-requirements) and [throttling](https://learn.microsoft.com/en-us/graph/throttling) before changing refresh behavior.
