# Microsoft Graph preview

Use the [offline demo](../README.md) for development and benchmarks. Live use requires tenant authorization. Legal and tenant clearance for production remains open.

## Connect a work or school test account

1. Use your own [Entra desktop app registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-registration) with the redirect URI `teamslite://auth/callback`. Never bundle a client secret.
2. In **Accounts → Connect Work Account (Preview)**, enter a label, tenant and client ID. Microsoft sign-in uses OAuth 2.0 with PKCE and requests `offline_access`, `User.Read` and `Chat.Read`. You can also paste a delegated access token.
3. Leave sending off unless you have approval for `ChatMessage.Send`. Reactions are unavailable over Graph.

The app loads chats when you connect. Use ⌘R to refresh and **Load older messages** for history. There is no background polling. Tokens live in macOS Keychain. Account metadata, drafts and recent messages are stored under `~/Library/Application Support/teams-lite`. Remove an account from the Accounts menu to clear its local data.

## Before distribution

- Review the applicable tenant agreement, [Online Services terms](https://www.microsoft.com/licensing/terms/product/ForOnlineServices/All) and [API terms](https://learn.microsoft.com/en-us/legal/microsoft-apis/terms-of-use) with counsel. Confirm the proposed workflows are permitted.
- Review [identity terms](https://learn.microsoft.com/en-us/legal/microsoft-identity-platform/terms-of-use), privacy, consent, revocation, retention and [branding](https://www.microsoft.com/en-us/legal/intellectualproperty/trademarks).
- Check [Teams polling requirements](https://learn.microsoft.com/en-us/graph/api/resources/teams-api-overview?view=graph-rest-1.0#polling-requirements) and [throttling](https://learn.microsoft.com/en-us/graph/throttling) before changing refresh behavior.
