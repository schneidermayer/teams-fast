import SwiftUI
import TeamsLiteCore

struct MessageSearchView: View {
    let coordinator: AppCoordinator
    var focusedTarget: FocusState<FocusTarget?>.Binding
    let onDismissRestoreFocus: () -> Void
    let onOpenedResult: () -> Void

    @State private var query: String = ""
    @State private var highlightedIndex: Int = 0

    var body: some View {
        let results = coordinator.searchMessages(
            matching: query,
            scope: coordinator.messageSearchScope,
            limit: 60
        )

        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismissRestoreFocus()
                }

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search local messages…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused(focusedTarget, equals: .messageSearch)
                        .onSubmit {
                            openHighlighted(in: results)
                        }

                    Picker("Scope", selection: scopeBinding) {
                        ForEach(MessageSearchScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)

                    Text("ESC")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)

                Divider()

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Type to search message text or sender names locally.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if results.isEmpty {
                    Text("No matching messages found.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                resultRow(item: item, isHighlighted: index == highlightedIndex)
                                    .onTapGesture {
                                        open(item)
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 340)
                }
            }
            .frame(width: 600)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
            .padding(.bottom, 90)
        }
        .onChange(of: query) { _, _ in
            highlightedIndex = 0
        }
        .onChange(of: coordinator.messageSearchScope) { _, _ in
            highlightedIndex = 0
        }
        .onKeyPress(.escape) {
            onDismissRestoreFocus()
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard !results.isEmpty else { return .handled }
            highlightedIndex = min(highlightedIndex + 1, results.count - 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !results.isEmpty else { return .handled }
            highlightedIndex = max(highlightedIndex - 1, 0)
            return .handled
        }
        .onKeyPress(.return) {
            openHighlighted(in: results)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Local message search")
    }

    private var scopeBinding: Binding<MessageSearchScope> {
        Binding(
            get: { coordinator.messageSearchScope },
            set: { coordinator.messageSearchScope = $0 }
        )
    }

    private func resultRow(item: MessageSearchResult, isHighlighted: Bool) -> some View {
        let toneColor = coordinator.workspaces[item.destination.accountID]?.profile.badgeTone.color ?? .accentColor

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isHighlighted ? .white : toneColor)
                    .frame(width: 7, height: 7)

                Text(item.accountName)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(isHighlighted ? .white : toneColor)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.75) : .secondary)

                Text(item.conversationTitle)
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(isHighlighted ? .white : .primary)

                if item.isThreadReply {
                    Text("Thread")
                        .font(.caption2)
                        .foregroundStyle(isHighlighted ? .white : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (isHighlighted ? Color.white.opacity(0.2) : Color.primary.opacity(0.08)),
                            in: Capsule()
                        )
                }

                Spacer()

                Text(Self.dateFormatter.string(from: item.timestamp))
                    .font(.caption2)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.senderName)
                    .font(.callout)
                    .fontWeight(.semibold)
                    .foregroundStyle(isHighlighted ? .white : .primary)
                Text(item.body)
                    .font(.callout)
                    .foregroundStyle(isHighlighted ? .white.opacity(0.9) : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHighlighted ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityLabel("\(item.accountName), \(item.conversationTitle), \(item.senderName): \(item.body)")
    }

    private func openHighlighted(in results: [MessageSearchResult]) {
        guard !results.isEmpty else { return }
        let safeIndex = min(max(highlightedIndex, 0), results.count - 1)
        open(results[safeIndex])
    }

    private func open(_ item: MessageSearchResult) {
        _ = coordinator.openDestination(item.destination)
        onOpenedResult()
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}
