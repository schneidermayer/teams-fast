# Microsoft Graph preview

Use the [offline demo](../README.md) for development and benchmarks. Live use requires tenant authorization; legal and tenant clearance for production remains open.

## Connect a work or school test account

1. Create an [Entra desktop app registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-registration) with redirect URI `teamslite://auth/callback`. Never bundle a client secret.
2. Open **Accounts → Connect Work Account (Preview)** and enter a label, tenant, and client ID. Sign-in uses OAuth 2.0 with PKCE (`offline_access`, `User.Read`, `Chat.Read`, plus optional `Calendars.Read` and `Mail.Read`), or you can paste a delegated access token.
3. Leave write access off unless your tenant approves `ChatMessage.Send`, `Calendars.ReadWrite`, `Mail.ReadWrite`, and `Mail.Send`. Reactions are unavailable over Graph.

The app loads chats, calendar events, and mail folders (when their scopes are enabled) on connect. Use `⌘R` to refresh and **Load older messages** for chat history — there is no background polling. Tokens live in macOS Keychain; account metadata, drafts, chats, calendar events, and mail cache live under `~/Library/Application Support/teams-lite`. Remove an account from the **Accounts** menu to wipe all its local data.

## Before distribution

- Review the tenant agreement, [Online Services terms](https://www.microsoft.com/licensing/terms/product/ForOnlineServices/All), and [API terms](https://learn.microsoft.com/en-us/legal/microsoft-apis/terms-of-use) with counsel.
- Review [identity terms](https://learn.microsoft.com/en-us/legal/microsoft-identity-platform/terms-of-use), privacy, consent, revocation, retention, and [branding](https://learn.microsoft.com/en-us/legal/intellectualproperty/trademarks).
- Check [Teams polling requirements](https://learn.microsoft.com/en-us/graph/api/resources/teams-api-overview?view=graph-rest-1.0#polling-requirements) and [throttling](https://learn.microsoft.com/en-us/graph/throttling) before changing refresh behavior.
