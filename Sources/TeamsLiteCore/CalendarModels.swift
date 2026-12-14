import Foundation

public enum CalendarResponseStatus: String, Hashable, Sendable, Codable, CaseIterable {
    case none
    case organizer
    case accepted
    case tentative
    case declined

    public var label: String {
        switch self {
        case .none: return "No response"
        case .organizer: return "Organizer"
        case .accepted: return "Accepted"
        case .tentative: return "Tentative"
        case .declined: return "Declined"
        }
    }
}

public struct CalendarAttendee: Equatable, Hashable, Sendable, Codable {
    public let name: String
    public let email: String
    public let status: CalendarResponseStatus
    public let isOrganizer: Bool

    public init(name: String, email: String, status: CalendarResponseStatus = .none, isOrganizer: Bool = false) {
        self.name = name
        self.email = email
        self.status = status
        self.isOrganizer = isOrganizer
    }
}

public struct CalendarEvent: Equatable, Sendable, Identifiable, Codable {
    public let key: CalendarEventKey
    public var id: CalendarEventKey { key }
    public var eventID: CalendarEventID { key.eventID }
    public let subject: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let organizerName: String
    public let organizerEmail: String?
    public let attendees: [CalendarAttendee]
    public let bodyPreview: String
    public let onlineMeetingURL: URL?
    public var responseStatus: CalendarResponseStatus
    public let isCancelled: Bool

    public var durationMinutes: Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }

    public init(
        key: CalendarEventKey,
        subject: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        organizerName: String,
        organizerEmail: String? = nil,
        attendees: [CalendarAttendee] = [],
        bodyPreview: String = "",
        onlineMeetingURL: URL? = nil,
        responseStatus: CalendarResponseStatus = .none,
        isCancelled: Bool = false
    ) {
        self.key = key
        self.subject = subject
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.organizerName = organizerName
        self.organizerEmail = organizerEmail
        self.attendees = attendees
        self.bodyPreview = bodyPreview
        self.onlineMeetingURL = onlineMeetingURL
        self.responseStatus = responseStatus
        self.isCancelled = isCancelled
    }
}

public struct CreateCalendarEventRequest: Equatable, Sendable {
    public let accountID: AccountID
    public let sessionGeneration: SessionGeneration
    public let subject: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let attendeeEmails: [String]
    public let notes: String
    public let isOnlineMeeting: Bool

    public init(
        accountID: AccountID,
        sessionGeneration: SessionGeneration,
        subject: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        attendeeEmails: [String] = [],
        notes: String = "",
        isOnlineMeeting: Bool = true
    ) {
        self.accountID = accountID
        self.sessionGeneration = sessionGeneration
        self.subject = subject
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.attendeeEmails = attendeeEmails
        self.notes = notes
        self.isOnlineMeeting = isOnlineMeeting
    }
}

public enum CalendarViewMode: String, CaseIterable, Sendable, Identifiable {
    case day
    case week
    case agenda

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .agenda: return "Agenda"
        }
    }
}
