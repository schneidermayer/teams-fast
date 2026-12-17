import SwiftUI
import TeamsFastCore

struct SharedView: View {
    let workspace: AccountWorkspace
    let conversation: Conversation
    let jump: (Destination) -> Void

    private struct Item: Identifiable {
        let message: ChatMessage
        let links: [URL]
        var id: MessageKey { message.key }
    }

    @State private var items: [Item] = []
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            TextField("Filter shared files, links and images", text: $query)
                .textFieldStyle(.roundedBorder).padding()
            let matches = items.filter {
                query.isEmpty || $0.message.senderName.localizedStandardContains(query)
                    || $0.message.body.localizedStandardContains(query)
            }
            if matches.isEmpty {
                ContentUnavailableView("No matches in loaded messages", systemImage: "link")
            } else {
                List(matches) { item in
                    let message = item.message
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(message.senderName).bold()
                            Text(message.timestamp, format: .dateTime.day().month().hour().minute()).foregroundStyle(.secondary)
                            Spacer()
                            Button("Go to message") {
                                jump(Destination(accountID: item.id.accountID, sessionGeneration: workspace.sessionGeneration,
                                                 chatID: item.id.chatID, targetMessageID: item.id.messageID))
                            }
                            if workspace.isWorkAccount,
                               let url = SharedContent.messageURL(item.id, in: conversation, profile: workspace.profile) {
                                Link("Open in Teams", destination: url)
                            }
                        }
                        Text(message.body).lineLimit(2)
                        ForEach(item.links, id: \.self) { url in
                            if !MeetingHandoff.isPermittedMeetingURL(url) {
                                Link(url.absoluteString, destination: url).lineLimit(1).help(url.absoluteString)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 6)
                }
                .listStyle(.plain)
            }
        }
        .task(id: workspace.timelineRevision) {
            let messages = workspace.messages(for: conversation.chatID)
            let result = await Self.collect(messages)
            if !Task.isCancelled { items = result }
        }
    }

    nonisolated private static func collect(_ messages: [ChatMessage]) async -> [Item] {
        var items: [Item] = []
        for message in messages.reversed() {
            if Task.isCancelled { break }
            var seen = Set<URL>()
            let links = SharedContent.links(in: message.body).map(\.url).filter { seen.insert($0).inserted }
            // Older caches kept only the localized alt text.
            let legacyImage = message.body.contains("Bild") && message.body.split(separator: "\n").contains("Bild")
            if !links.isEmpty || message.body.contains("[Image]") || message.body.contains("[File]") || legacyImage {
                items.append(Item(message: message, links: links))
            }
        }
        return items
    }
}

struct ParticipantsView: View {
    let workspace: AccountWorkspace
    let conversation: Conversation
    @State private var loading = true
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading) {
            Text("Participants").font(.headline)
            TextField("Find a person", text: $query)
            let names = workspace.participantNames(in: conversation)
            let matches = names.filter { query.isEmpty || $0.localizedStandardContains(query) }
            List(matches.indices, id: \.self) { index in
                Label(matches[index], systemImage: "person.circle").textSelection(.enabled)
            }
            .overlay {
                if names.isEmpty && loading {
                    ProgressView().controlSize(.small)
                } else if matches.isEmpty {
                    Text(names.isEmpty ? "No participant names available" : "No matching participants")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding().frame(width: 300, height: 320)
        .task(id: conversation.key) {
            await workspace.loadParticipants(in: conversation.key)
            loading = false
        }
    }
}
