import SwiftUI
import TeamsLiteCore

struct QuickSwitcherView: View {
    let coordinator: AppCoordinator
    var focusedTarget: FocusState<FocusTarget?>.Binding
    let onDismissRestoreFocus: () -> Void
    let onOpenedConversation: () -> Void

    @State private var query: String = ""
    @State private var highlightedIndex: Int = 0

    var body: some View {
        let results = coordinator.quickSwitchResults(matching: query)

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
                    TextField("Jump to a chat or channel in \(coordinator.selectedWorkspace?.profile.displayName ?? "workspace")…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused(focusedTarget, equals: .quickSwitcher)
                        .onSubmit {
                            openHighlighted(in: results)
                        }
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

                if results.isEmpty {
                    Text("No matching conversations")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(18)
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
                    .frame(maxHeight: 280)
                }
            }
            .frame(width: 480)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
            .padding(.bottom, 120)
        }
        .onChange(of: query) { _, _ in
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
        .accessibilityLabel("Quick switcher")
    }

    private func resultRow(item: QuickSwitchItem, isHighlighted: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbolName)
                .foregroundStyle(isHighlighted ? .white : .secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.kind == .channel && item.title.hasPrefix("#") ? String(item.title.dropFirst()) : item.title)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundStyle(isHighlighted ? .white : .primary)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(isHighlighted ? .white.opacity(0.8) : .secondary)
                }
            }

            Spacer()

            if item.hasDraft {
                Text("Draft")
                    .font(.caption2)
                    .foregroundStyle(isHighlighted ? .white : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((isHighlighted ? Color.white.opacity(0.2) : Color.primary.opacity(0.08)), in: Capsule())
            }

            if item.unreadCount > 0 {
                Text("\(item.unreadCount)")
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(isHighlighted ? Color.primary : Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isHighlighted ? Color.white : Color.accentColor, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isHighlighted ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
        .accessibilityLabel("\(item.title), \(item.kind.accessibleKindLabel) in \(item.accountName)\(item.unreadCount > 0 ? ", \(item.unreadCount) unread" : "")")
    }

    private func openHighlighted(in results: [QuickSwitchItem]) {
        guard !results.isEmpty else { return }
        let safeIndex = min(max(highlightedIndex, 0), results.count - 1)
        open(results[safeIndex])
    }

    private func open(_ item: QuickSwitchItem) {
        _ = coordinator.openDestination(item.destination)
        onOpenedConversation()
    }
}
