import Foundation
import os
import Testing
@testable import TeamsLiteCore

private final class CountingCredentialStore: CredentialStore {
    private let storage = InMemoryCredentialStore()
    private let reads = OSAllocatedUnfairLock(initialState: 0)
    var readCount: Int { reads.withLock { $0 } }

    func load(for id: AccountID) throws -> StoredAccountCredentials? {
        reads.withLock { $0 += 1 }
        return try storage.load(for: id)
    }

    func save(_ credentials: StoredAccountCredentials) throws {
        if credentials.accessToken == "fail" { throw CredentialStoreError.encodingFailed }
        try storage.save(credentials)
    }

    func delete(for id: AccountID) throws {
        try storage.delete(for: id)
    }
}

@Suite("Session credentials")
struct CredentialStoreTests {
    private let first = AccountID("first")
    private let second = AccountID("second")

    private func credentials(_ id: AccountID, _ token: String, expiresAt: Date? = nil) -> StoredAccountCredentials {
        StoredAccountCredentials(
            accountID: id, tenantID: TenantID("tenant"), userID: UserID("user"),
            accessToken: token, refreshToken: "renew", expiresAt: expiresAt
        )
    }

    @Test("Read once per account, cache only successful writes, and forget on removal")
    func sessionCache() throws {
        let backing = CountingCredentialStore()
        let store = InMemoryCredentialStore(backedBy: backing)
        try backing.save(credentials(first, "one"))
        try backing.save(credentials(second, "two"))
        for _ in 0..<4 {
            #expect(try store.load(for: first)?.accessToken == "one")
            #expect(try store.load(for: second)?.accessToken == "two")
        }
        #expect(backing.readCount == 2)
        try store.save(credentials(first, "new"))
        #expect(throws: CredentialStoreError.encodingFailed) { try store.save(credentials(first, "fail")) }
        #expect(try store.load(for: first)?.accessToken == "new")
        #expect(backing.readCount == 2)
        try store.delete(for: first)
        #expect(try store.load(for: first) == nil)
        #expect(try store.load(for: second)?.accessToken == "two")
        #expect(backing.readCount == 3)
    }

    @Test("Refresh checks the backing store for account replacement before persisting a rotated token")
    func replacedDuringRefresh() async throws {
        let backing = CountingCredentialStore()
        let store = InMemoryCredentialStore(backedBy: backing)
        try store.save(credentials(first, "old", expiresAt: .distantPast))
        let replacement = credentials(first, "replacement")
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            try backing.save(replacement)
            let json = #"{"access_token":"rotated","refresh_token":"next","expires_in":3600}"#
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let provider = RefreshingGraphTokenProvider(
            store: store, configuration: EntraOAuthConfiguration(tenantID: "tenant"),
            oauthClient: EntraOAuthClient(transport: transport)
        )
        await #expect(throws: CancellationError.self) { try await provider.accessToken(for: first) }
        #expect(try store.load(for: first) == replacement)
        #expect(backing.readCount == 1)
        #expect(try backing.load(for: first) == replacement)
    }

    @Test("A fresh Keychain read preserves the exact credentials used to start a refresh")
    func expiryPrecision() throws {
        let client = EntraOAuthClient(now: { DemoFixtures.baseDate.addingTimeInterval(0.75) })
        let issued = client.makeCredentials(
            accountID: first, tenantID: TenantID("tenant"), userID: UserID("user"),
            tokenResponse: EntraTokenResponse(accessToken: "token", expiresIn: 3600)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(StoredAccountCredentials.self, from: encoder.encode(issued)) == issued)
    }
}
