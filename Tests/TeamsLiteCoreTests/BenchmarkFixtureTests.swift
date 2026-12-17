import Testing
@testable import TeamsLiteCore

@Suite("Deterministic Benchmark Fixtures")
struct BenchmarkFixtureTests {
    @Test("A 10,000-message channel materializes only the loaded pages and reindexes replies on prepend")
    @MainActor
    func boundedTimeline() async throws {
        let seeds = DemoFixtures.makeBenchmarkSeeds(single: true, conversationsPerAccount: 1, messagesPerConversation: 10_000)
        let (app, _) = AppCoordinator.makeCoordinator(from: seeds)
        await app.loadAll()
        let workspace = try #require(app.selectedWorkspace)
        let chat = ChatID("general")
        let initial = workspace.timelineSnapshot(for: chat)
        #expect(initial.rows.count == 200)
        let reply = try #require(initial.rows.last)
        #expect(reply.isReply)
        #expect(initial.rowIndexByMessageID[reply.message.messageID] == 199)

        await workspace.loadOlderMessages(for: chat)
        let updated = workspace.timelineSnapshot(for: chat)
        #expect(updated.rows.count == 250)
        #expect(updated.rowIndexByMessageID[reply.message.messageID] == 249)
        #expect(updated.rows.last == reply)
    }

    @Test("Benchmark fixture generates identical messages and ordering across repeated runs")
    func benchmarkFixtureIsDeterministic() {
        let first = DemoFixtures.makeBenchmarkPair(conversationsPerAccount: 12, messagesPerConversation: 60)
        let second = DemoFixtures.makeBenchmarkPair(conversationsPerAccount: 12, messagesPerConversation: 60)

        let single = DemoFixtures.makeBenchmarkSeeds(single: true, conversationsPerAccount: 12, messagesPerConversation: 60)
        #expect(single == [first.cedar])
        #expect(first.cedar == second.cedar)
        #expect(first.harbor == second.harbor)
        #expect(first.cedar.conversations.count == 12)
        #expect(first.harbor.conversations.count == 12)
        #expect(first.cedar.messagesByChat[ChatID("general")]?.count == 60)
        #expect(first.harbor.messagesByChat[ChatID("general")]?.count == 60)
    }
}
