import Foundation
import os

public struct PersistedAccountRecord: Equatable, Sendable, Identifiable, Codable {
    public var id: AccountID { profile.id }
    public let profile: AccountProfile
    public let configuration: GraphClientConfiguration
    public let addedAt: Date

    public init(
        profile: AccountProfile,
        configuration: GraphClientConfiguration,
        addedAt: Date = Date()
    ) {
        self.profile = profile
        self.configuration = configuration
        self.addedAt = addedAt
    }
}

public protocol AccountRegistryStore: Sendable {
    func loadAll() throws -> [PersistedAccountRecord]
    func upsert(_ record: PersistedAccountRecord) throws
    func delete(accountID: AccountID) throws
}

public final class FileAccountRegistryStore: AccountRegistryStore, Sendable {
    public let baseDirectory: URL
    private let lock = OSAllocatedUnfairLock()

    public init(baseDirectory: URL = FileAccountCacheStore.defaultApplicationSupportDirectory()) {
        self.baseDirectory = baseDirectory
    }

    public var registryFileURL: URL {
        baseDirectory.appendingPathComponent("accounts-registry.json", isDirectory: false)
    }

    public func loadAll() throws -> [PersistedAccountRecord] {
        try lock.withLock {
            try loadUnlocked()
        }
    }

    public func upsert(_ record: PersistedAccountRecord) throws {
        try lock.withLock {
            var records = (try? loadUnlocked()) ?? []
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            } else {
                records.append(record)
            }
            try saveUnlocked(records)
        }
    }

    public func delete(accountID: AccountID) throws {
        try lock.withLock {
            let fm = FileManager.default
            guard fm.fileExists(atPath: registryFileURL.path) else { return }
            var records = try loadUnlocked()
            let originalCount = records.count
            records.removeAll { $0.id == accountID }
            if records.count != originalCount {
                try saveUnlocked(records)
            }
        }
    }

    // MARK: - Private

    private func loadUnlocked() throws -> [PersistedAccountRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: registryFileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: registryFileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([PersistedAccountRecord].self, from: data)
    }

    private func saveUnlocked(_ records: [PersistedAccountRecord]) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: baseDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectory.path)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(records)

        let tempURL = baseDirectory.appendingPathComponent("accounts-registry-\(UUID().uuidString).tmp", isDirectory: false)
        try data.write(to: tempURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)

        if fm.fileExists(atPath: registryFileURL.path) {
            _ = try fm.replaceItemAt(registryFileURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: registryFileURL)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: registryFileURL.path)
    }
}

public final class InMemoryAccountRegistryStore: AccountRegistryStore, Sendable {
    private let storage = OSAllocatedUnfairLock<[PersistedAccountRecord]>(initialState: [])

    public init() {}

    public func loadAll() throws -> [PersistedAccountRecord] {
        storage.withLock { $0 }
    }

    public func upsert(_ record: PersistedAccountRecord) throws {
        storage.withLock { records in
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            } else {
                records.append(record)
            }
        }
    }

    public func delete(accountID: AccountID) throws {
        storage.withLock { records in
            records.removeAll { $0.id == accountID }
        }
    }
}
