import Testing
@testable import TeamsLiteCore

@Suite("Deterministic Benchmark Fixtures")
struct BenchmarkFixtureTests {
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
