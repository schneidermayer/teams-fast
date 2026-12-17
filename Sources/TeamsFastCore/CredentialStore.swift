import Foundation
import os
import Security

public struct StoredAccountCredentials: Equatable, Sendable, Codable {
    public let accountID: AccountID
    public let tenantID: TenantID
    public let userID: UserID
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date?
    public let scopes: [String]

    public init(
        accountID: AccountID,
        tenantID: TenantID,
        userID: UserID,
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        scopes: [String] = []
    ) {
        self.accountID = accountID
        self.tenantID = tenantID
        self.userID = userID
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scopes = scopes
    }

    public func isExpired(asOf now: Date = Date()) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= now
    }
}

public enum CredentialStoreError: Error, Equatable, Sendable, LocalizedError {
    case keychainFailure(OSStatus)
    case encodingFailed
    case decodingFailed

    public var errorDescription: String? {
        switch self {
        case .keychainFailure(let status):
            return "Credential store error (OSStatus \(status))."
        case .encodingFailed:
            return "Failed to encode credentials."
        case .decodingFailed:
            return "Failed to decode credentials."
        }
    }
}

public protocol CredentialStore: Sendable {
    func save(_ credentials: StoredAccountCredentials) throws
    func load(for accountID: AccountID) throws -> StoredAccountCredentials?
    func reload(for accountID: AccountID) throws -> StoredAccountCredentials?
    func delete(for accountID: AccountID) throws
}

public extension CredentialStore {
    func reload(for accountID: AccountID) throws -> StoredAccountCredentials? {
        try load(for: accountID)
    }
}

public final class KeychainCredentialStore: CredentialStore, Sendable {
    public let service: String

    // Keep legacy service name so existing Keychain credentials stay valid across the rename.
    public init(service: String = "com.teams-lite.credentials") {
        self.service = service
    }

    private func query(for accountID: AccountID? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let accountID { query[kSecAttrAccount as String] = accountID.rawValue }
        return query
    }

    public func save(_ credentials: StoredAccountCredentials) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(credentials) else {
            throw CredentialStoreError.encodingFailed
        }

        let baseQuery = query(for: credentials.accountID)
        let updateAttributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw CredentialStoreError.keychainFailure(updateStatus)
        }

        let addQuery = baseQuery.merging(updateAttributes) { _, value in value }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CredentialStoreError.keychainFailure(addStatus)
        }
    }

    public func load(for accountID: AccountID) throws -> StoredAccountCredentials? {
        var query = query(for: accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw CredentialStoreError.keychainFailure(status)
        }
        guard let data = item as? Data else {
            throw CredentialStoreError.decodingFailed
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let credentials = try? decoder.decode(StoredAccountCredentials.self, from: data) else {
            throw CredentialStoreError.decodingFailed
        }
        return credentials
    }

    public func delete(for accountID: AccountID) throws {
        let status = SecItemDelete(query(for: accountID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychainFailure(status)
        }
    }
}

public final class InMemoryCredentialStore: CredentialStore, Sendable {
    private let storage = OSAllocatedUnfairLock<[AccountID: StoredAccountCredentials]>(initialState: [:])
    private let backing: (any CredentialStore)?

    public init(backedBy backing: (any CredentialStore)? = nil) {
        self.backing = backing
    }

    public func save(_ credentials: StoredAccountCredentials) throws {
        try storage.withLock { map in
            try backing?.save(credentials)
            map[credentials.accountID] = credentials
        }
    }

    public func load(for accountID: AccountID) throws -> StoredAccountCredentials? {
        try read(accountID, fresh: false)
    }

    public func reload(for accountID: AccountID) throws -> StoredAccountCredentials? {
        try read(accountID, fresh: true)
    }

    private func read(_ accountID: AccountID, fresh: Bool) throws -> StoredAccountCredentials? {
        try storage.withLock { map in
            if let cached = map[accountID], !fresh || backing == nil { return cached }
            map[accountID] = nil
            guard let saved = try backing?.reload(for: accountID), saved.accountID == accountID else { return nil }
            map[accountID] = saved
            return saved
        }
    }

    public func delete(for accountID: AccountID) throws {
        try storage.withLock { map in
            map.removeValue(forKey: accountID)
            try backing?.delete(for: accountID)
        }
    }
}
