# Before connecting a live account

Reviewed on 14 December 2026

teams-lite runs completely offline by default with two invented demo workspaces (Cedar and Harbor). It includes an opt-in, zero-dependency Microsoft Entra OAuth 2.0 + PKCE sign-in and read-only Microsoft Graph preview (`Chat.Read`, manual refresh only, macOS Keychain token storage, `teamslite://auth/callback` redirect, and zero background polling) behind an explicit preview sheet. Legal and tenant clearance remain open before enabling live sign-in in production. The [MIT license](../LICENSE) covers the project code. Rights to use an online service, its data and its branding are separate.

## Is the proposed use permitted?

Microsoft's [Online Services Acceptable Use Policy](https://www.microsoft.com/licensing/terms/product/ForOnlineServices/All) restricts how customers and people accessing the service through them may use it. It includes a restriction on using the service “to replicate product functionality” and limits scraping, reverse engineering and bypassing API limits. Violation can lead to suspension.

The [Microsoft API Terms, sections 2–5](https://learn.microsoft.com/en-us/legal/microsoft-apis/terms-of-use) allow integrations subject to conditions. A documented endpoint alone does not settle whether a standalone client is allowed under a given agreement. Before live use, identify the applicable customer agreement and tenant policies. Seek legal review or written clarification from Microsoft on the proposed chat, channel and multi-account workflows. Record which uses and environments are permitted. Keep the offline demo useful independently of this decision.

Use invented fixtures for performance testing. Section 3(b)(9) restricts using the APIs or data obtained through them to benchmark a Microsoft offering without express written permission under an agreement.

## Candidate path if authorized

1. Use a project-owned [desktop app registration](https://learn.microsoft.com/en-us/entra/identity-platform/scenario-desktop-app-registration) with redirect URI `teamslite://auth/callback` and delegated OAuth 2.0 + PKCE sign-in (`ASWebAuthenticationSession`, `EntraOAuthClient`, refresh-token renewal in Keychain). Register for the appropriate organizational audience. Respect each tenant's consent and device policies. Never ship a client secret or present the app as another client.
2. Start with one permitted work or school test account, then two. Request the least access needed for the action being tested. Each account needs its own consent and session. Personal accounts are outside this first evaluation.
3. Refresh on explicit user action initially. Microsoft's [Teams polling requirements](https://learn.microsoft.com/en-us/graph/api/resources/teams-api-overview?view=graph-rest-1.0#polling-requirements) generally limit automated change checks for a resource to once a day. Avoid a repeating refresh timer. Follow [throttling guidance](https://learn.microsoft.com/en-us/graph/throttling).
4. Evaluate [change notifications for chat messages](https://learn.microsoft.com/en-us/graph/teams-changenotifications-chatMessage) separately. [Webhook delivery](https://learn.microsoft.com/en-us/graph/change-notifications-delivery-webhooks) needs a public HTTPS receiver. A relay would introduce a service operator and a new data flow. Review payload minimization, subscription renewal, validation, cost and privacy before promising background alerts. The offline demo simulates delivery.

| User action | Candidate delegated permission | API reference |
| --- | --- | --- |
| List chat metadata only | `Chat.ReadBasic` | [List chats](https://learn.microsoft.com/en-us/graph/api/chat-list?view=graph-rest-1.0) |
| Read history and list chats | `Chat.Read` | [List chat messages](https://learn.microsoft.com/en-us/graph/api/chat-list-messages?view=graph-rest-1.0) |
| Explicitly send to an existing chat | `ChatMessage.Send` | [Send a chat message](https://learn.microsoft.com/en-us/graph/api/chat-post-messages?view=graph-rest-1.0) |

These permissions cover chats. Channel threads, reactions and search require separate API and permission review.

## Distribution checklist

- **Credentials and user data.** Keep sign-in secrets in the platform's protected credential store. Minimize cached data, isolate it by account, define expiration and test deletion after removal or revoked consent. Document any third-party processing and assess applicable data protection obligations before enabling it.
- **User terms.** Review [Microsoft identity platform terms, section 2](https://learn.microsoft.com/en-us/legal/microsoft-identity-platform/terms-of-use) and the API terms. Prepare an accessible online privacy statement, appropriate end-user terms including Microsoft's required warranty and liability disclaimers, consent and revocation instructions, and an incident response process.
- **Name and artwork.** Use original visuals and truthful descriptive references to compatibility. Review [Microsoft's brand guidelines](https://www.microsoft.com/en-us/legal/intellectualproperty/trademarks) and check similar marks in the intended markets using [EUIPO's search guidance](https://www.euipo.europa.eu/en/trade-marks/before-applying/availability). A preliminary name search cannot establish clearance.
- **Source and assets.** Track origin, revision, license and notices for code, dependency builds, fonts and other assets. [Drift's MIT license](https://github.com/domknez/drift/blob/eb807139b2aa8be8cb0923b674dd604f7c6285db/LICENSE) requires the copyright and permission notice in copies or substantial portions. Do not copy another app's registration identifiers, private service calls or branding. No upstream implementation is included here.
