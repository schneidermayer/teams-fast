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
        if isAllDay {
            let calendar = Calendar.current
            self.start = calendar.startOfDay(for: start)
            self.end = max(calendar.startOfDay(for: end), calendar.date(byAdding: .day, value: 1, to: self.start)!)
        } else {
            self.start = start
            self.end = max(end, start.addingTimeInterval(15 * 60))
        }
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
        case .week: return "Work week"
        case .agenda: return "Agenda"
        }
    }
}

/// Horizontal lanes are shared only by meetings that overlap on this day.
public struct CalendarBlock: Identifiable {
    public let event: CalendarEvent
    public var id: CalendarEventKey { event.key }
    public let startMinute: Int
    public let endMinute: Int
    public let lane: Int
    public private(set) var laneCount = 1

    public static func layout(_ events: [CalendarEvent], on day: Date, calendar: Calendar = .current) -> [Self] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        func minute(_ date: Date) -> Int {
            if date <= start { return 0 }
            if date >= end { return 1440 }
            return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        }

        var blocks: [Self] = []
        var laneEnds: [Int] = []
        var groupStart = 0
        for event in events.sorted(by: { $0.start < $1.start }) where !event.isAllDay && event.end > start && event.start < end {
            let first = minute(event.start)
            let last = min(1440, max(first + 15, minute(event.end)))
            if laneEnds.allSatisfy({ $0 <= first }) {
                groupStart = blocks.count
                laneEnds.removeAll(keepingCapacity: true)
            }
            let lane = laneEnds.firstIndex { $0 <= first } ?? laneEnds.count
            if lane == laneEnds.count {
                laneEnds.append(last)
                for index in groupStart..<blocks.count { blocks[index].laneCount = laneEnds.count }
            } else {
                laneEnds[lane] = last
            }
            blocks.append(Self(event: event, startMinute: first, endMinute: last, lane: lane, laneCount: laneEnds.count))
        }
        return blocks
    }
}
