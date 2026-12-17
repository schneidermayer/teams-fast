import Foundation

public enum DestinationNotificationCodec {
    public static let accountIDKey = "teams-fast.accountID"
    public static let sessionGenerationKey = "teams-fast.sessionGeneration"
    public static let chatIDKey = "teams-fast.chatID"
    public static let threadRootMessageIDKey = "teams-fast.threadRootMessageID"
    public static let targetMessageIDKey = "teams-fast.targetMessageID"

    public static func encode(
        destination: Destination,
        messageKey: MessageKey? = nil
    ) -> [String: String] {
        var dict: [String: String] = [
            accountIDKey: destination.accountID.rawValue,
            sessionGenerationKey: String(destination.sessionGeneration.rawValue),
            chatIDKey: destination.chatID.rawValue,
        ]
        dict[threadRootMessageIDKey] = destination.threadRootMessageID?.rawValue
        dict[targetMessageIDKey] = (destination.targetMessageID ?? messageKey?.messageID)?.rawValue
        return dict
    }

    public static func decode(from userInfo: [AnyHashable: Any]) -> Destination? {
        guard let rawAccount = userInfo[accountIDKey] as? String, !rawAccount.isEmpty,
              let rawChat = userInfo[chatIDKey] as? String, !rawChat.isEmpty
        else {
            return nil
        }

        let generationValue: UInt64?
        if let genString = userInfo[sessionGenerationKey] as? String {
            generationValue = UInt64(genString)
        } else if let genNumber = userInfo[sessionGenerationKey] as? NSNumber, genNumber.int64Value > 0 {
            generationValue = genNumber.uint64Value
        } else {
            generationValue = nil
        }

        guard let validGeneration = generationValue, validGeneration >= 1 else {
            return nil
        }

        func messageID(for key: String) -> MessageID? {
            guard let raw = userInfo[key] as? String, !raw.isEmpty else { return nil }
            return MessageID(raw)
        }

        return Destination(
            accountID: AccountID(rawAccount),
            sessionGeneration: SessionGeneration(validGeneration),
            chatID: ChatID(rawChat),
            threadRootMessageID: messageID(for: threadRootMessageIDKey),
            targetMessageID: messageID(for: targetMessageIDKey)
        )
    }
}

public protocol NotificationDelivering: Sendable {
    @MainActor func post(alert: InAppAlert)
}
