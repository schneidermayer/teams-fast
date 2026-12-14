import Foundation

public enum DestinationNotificationCodec {
    public static let accountIDKey = "teams-lite.accountID"
    public static let sessionGenerationKey = "teams-lite.sessionGeneration"
    public static let chatIDKey = "teams-lite.chatID"
    public static let threadRootMessageIDKey = "teams-lite.threadRootMessageID"
    public static let targetMessageIDKey = "teams-lite.targetMessageID"

    public static func encode(
        destination: Destination,
        messageKey: MessageKey? = nil
    ) -> [String: String] {
        var dict: [String: String] = [
            accountIDKey: destination.accountID.rawValue,
            sessionGenerationKey: String(destination.sessionGeneration.rawValue),
            chatIDKey: destination.chatID.rawValue,
        ]
        if let rootID = destination.threadRootMessageID {
            dict[threadRootMessageIDKey] = rootID.rawValue
        }
        if let targetID = destination.targetMessageID ?? messageKey?.messageID {
            dict[targetMessageIDKey] = targetID.rawValue
        }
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

        let threadRoot: MessageID?
        if let rawRoot = userInfo[threadRootMessageIDKey] as? String, !rawRoot.isEmpty {
            threadRoot = MessageID(rawRoot)
        } else {
            threadRoot = nil
        }

        let targetMessage: MessageID?
        if let rawTarget = userInfo[targetMessageIDKey] as? String, !rawTarget.isEmpty {
            targetMessage = MessageID(rawTarget)
        } else {
            targetMessage = nil
        }

        return Destination(
            accountID: AccountID(rawAccount),
            sessionGeneration: SessionGeneration(validGeneration),
            chatID: ChatID(rawChat),
            threadRootMessageID: threadRoot,
            targetMessageID: targetMessage
        )
    }
}

public protocol NotificationDelivering: Sendable {
    @MainActor func post(alert: InAppAlert)
}
