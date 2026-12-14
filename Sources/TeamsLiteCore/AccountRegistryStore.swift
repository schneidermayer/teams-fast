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
            var records = try loadUnlocked()
            if let index = records.firstIndex(where: { $0.id == record.id }) {
                records[index] = record
            } else {
                records.append(record)
            }
            try AccountFile.save(records, to: registryFileURL)
        }
    }

    public func delete(accountID: AccountID) throws {
        try lock.withLock {
            var records = try loadUnlocked()
            let originalCount = records.count
            records.removeAll { $0.id == accountID }
            if records.count != originalCount {
                try AccountFile.save(records, to: registryFileURL)
            }
        }
    }

    private func loadUnlocked() throws -> [PersistedAccountRecord] {
        try AccountFile.load([PersistedAccountRecord].self, from: registryFileURL) ?? []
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
