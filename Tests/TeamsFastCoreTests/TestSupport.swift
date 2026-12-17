import Foundation
import os
@testable import TeamsFastCore

final class MockHTTPTransport: HTTPTransport {
    private let requests = OSAllocatedUnfairLock(initialState: [URLRequest]())
    private let handler: @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)

    init(handler: @escaping @Sendable (URLRequest) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.withLock { $0.append(request) }
        return try handler(request)
    }

    func recordedRequests() -> [URLRequest] {
        requests.withLock { $0 }
    }
}

func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("teams-fast-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}
