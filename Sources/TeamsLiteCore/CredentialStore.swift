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
    func delete(for accountID: AccountID) throws
    func listAccountIDs() throws -> [AccountID]
}

public final class KeychainCredentialStore: CredentialStore, Sendable {
    public let service: String

    public init(service: String = "com.teams-lite.credentials") {
        self.service = service
    }

    public func save(_ credentials: StoredAccountCredentials) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(credentials) else {
            throw CredentialStoreError.encodingFailed
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: credentials.accountID.rawValue,
        ]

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

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CredentialStoreError.keychainFailure(addStatus)
        }
    }

    public func load(for accountID: AccountID) throws -> StoredAccountCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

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
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.rawValue,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CredentialStoreError.keychainFailure(status)
        }
    }

    public func listAccountIDs() throws -> [AccountID] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw CredentialStoreError.keychainFailure(status)
        }
        guard let items = result as? [[String: Any]] else {
            return []
        }
        return items.compactMap { dict in
            (dict[kSecAttrAccount as String] as? String).map(AccountID.init)
        }
    }
}

public final class InMemoryCredentialStore: CredentialStore, Sendable {
    private let storage = OSAllocatedUnfairLock<[AccountID: StoredAccountCredentials]>(initialState: [:])

    public init() {}

    public func save(_ credentials: StoredAccountCredentials) throws {
        storage.withLock { map in
            map[credentials.accountID] = credentials
        }
    }

    public func load(for accountID: AccountID) throws -> StoredAccountCredentials? {
        storage.withLock { map in
            map[accountID]
        }
    }

    public func delete(for accountID: AccountID) throws {
        _ = storage.withLock { map in
            map.removeValue(forKey: accountID)
        }
    }

    public func listAccountIDs() throws -> [AccountID] {
        storage.withLock { map in
            Array(map.keys)
        }
    }
}
