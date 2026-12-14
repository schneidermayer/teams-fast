import SwiftUI
import TeamsLiteCore

struct InAppAlertOverlay: View {
    let coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            Spacer()
            ForEach(coordinator.alerts.prefix(3)) { alert in
                alertCard(alert)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.bottom, 88)
        .padding(.trailing, 16)
    }

    private func alertCard(_ alert: InAppAlert) -> some View {
        let toneColor = coordinator.workspaces[alert.destination.accountID]?.profile.badgeTone.color ?? .accentColor

        return HStack(alignment: .top, spacing: 10) {
            Button {
                _ = coordinator.openAlert(alert)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(toneColor)
                            .frame(width: 7, height: 7)
                        Text("\(alert.accountName) · \(alert.conversationTitle)")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(toneColor)
                    }

                    Text(alert.senderName)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)

                    Text(alert.preview)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New message in \(alert.accountName), \(alert.conversationTitle) from \(alert.senderName): \(alert.preview). Activate to open conversation.")

            Button {
                coordinator.dismissAlert(alert.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss alert")
        }
        .padding(12)
        .frame(width: 330)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(toneColor.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
}
