# Microsoft Graph preview

Use the [offline demo](../README.md) for development and benchmarks. Live use requires tenant authorization; legal and tenant clearance for production remains open.

## Connect a work or school account

1. Open **Accounts → Connect Work Account (Preview)**. The default sign-in profile uses the public Microsoft Teams desktop application ID and its native-client redirect.
2. Enter a workspace name such as **SBB** or **Zühlke**, then select **Sign in with Microsoft Teams**. Repeat the flow for the second organization. An optional email prefills the Microsoft sign-in page.
3. For a guest organization, enter its tenant ID or domain in **Sign-in settings**. A custom Entra client ID switches back to the `teamslite://auth/callback` registration flow.

Leaving the tenant blank uses the [`organizations` authority](https://learn.microsoft.com/en-us/entra/identity-platform/msal-client-application-configuration#authority). After Microsoft sign-in, teams-lite takes the organization ID from the access token's `tid` claim and requests the signed-in profile with `/me`. Each account uses its own organization ID for token refresh. Custom registrations retain the previous `/organization` fallback if the token has no tenant claim.

The Teams profile requests `offline_access` plus fully qualified Graph scopes: `User.Read`, `Chat.Read`, and optionally `Calendars.Read`/`Calendars.ReadWrite`, `Mail.Read`/`Mail.ReadWrite`, `ChatMessage.Send`, and `Mail.Send`. Do not combine `.default` with resource-specific scopes; Entra rejects that request with AADSTS70011. `.default` alone can also omit `Chat.Read`, which returns HTTP 403 when loading chats. Remove and reconnect any account created with the old scope list.

The embedded sign-in window intercepts the HTTPS `common/oauth2/nativeclient` redirect before it is loaded. The callback is validated against the exact redirect and PKCE state. Tenant policy, Conditional Access, device compliance, and broker requirements still apply; using the Teams application identity does not bypass them.

A controlled capture of Microsoft Teams 26304.1206.5384.1209 verified its desktop user agent and showed that authentic Teams chat uses `api.spaces.skype.com` tokens and Teams-native endpoints rather than Graph `/me/chats`. teams-lite's Graph adapter is therefore an interoperability path, not a byte-for-byte implementation of the native Teams chat protocol.

A custom registration requests `User.Read`, `Chat.Read`, and optionally `Calendars.Read` and `Mail.Read`. Leave write access off unless your tenant approves `ChatMessage.Send`, `Calendars.ReadWrite`, `Mail.ReadWrite`, and `Mail.Send`. Reactions are unavailable over Graph.

The app loads chats, calendar events, and mail folders (when their scopes are enabled) on connect. Use `⌘R` to refresh and **Load older messages** for chat history — there is no background polling. Tokens live in macOS Keychain; account metadata, drafts, chats, calendar events, and mail cache live under `~/Library/Application Support/teams-lite`. Remove an account from the **Accounts** menu to wipe all its local data.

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
