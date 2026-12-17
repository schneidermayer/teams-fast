import Foundation

public extension AccountWorkspace {
    var selectedCalendarEvent: CalendarEvent? {
        guard let selectedCalendarEventID else { return nil }
        return calendarEvents.first { $0.eventID == selectedCalendarEventID }
    }

    var upcomingEvents: [CalendarEvent] {
        let anchor = calendarToday
        return calendarEvents.filter { !$0.isCancelled && $0.end >= anchor }
    }

    func events(on day: Date, calendar: Calendar = .current) -> [CalendarEvent] {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return calendarEvents.filter { $0.start < dayEnd && $0.end > dayStart }
    }

    func selectCalendarEvent(_ eventID: CalendarEventID?) {
        guard !isSignedOut else { return }
        selectedCalendarEventID = eventID
        guard let event = selectedCalendarEvent, !visibleCalendarEvents.contains(where: { $0.eventID == eventID }) else { return }
        calendarFocusDate = event.start
        if calendarViewMode == .week, event.start >= calendarWindow.end { calendarViewMode = .day }
    }

    var calendarToday: Date { isDemoService ? DemoFixtures.baseDate : Date() }

    var calendarWindow: DateInterval {
        let calendar = Calendar.current
        var start = calendar.startOfDay(for: calendarFocusDate)
        let days: Int
        switch calendarViewMode {
        case .day: days = 1
        case .week:
            let offset = (calendar.component(.weekday, from: start) + 5) % 7
            start = calendar.date(byAdding: .day, value: -offset, to: start)!
            days = 5
        case .agenda: days = 14
        }
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: days, to: start)!)
    }

    var visibleCalendarEvents: [CalendarEvent] {
        let window = calendarWindow
        return calendarEvents.filter { $0.start < window.end && $0.end > window.start }
    }

    func selectVisibleCalendarEvent() {
        let visible = visibleCalendarEvents
        guard !visible.contains(where: { $0.eventID == selectedCalendarEventID }) else { return }
        let today = calendarToday
        let focus = Calendar.current.isDate(calendarFocusDate, inSameDayAs: today) ? today : calendarWindow.start
        let nearest = visible.first { !$0.isCancelled && $0.end > focus } ?? visible.last
        selectedCalendarEventID = nearest?.eventID
    }

    func showCalendarWindow() async {
        selectVisibleCalendarEvent()
        let window = calendarWindow
        if let loadedCalendarRange, loadedCalendarRange.start <= window.start, loadedCalendarRange.end >= window.end { return }
        await loadCalendar()
    }

    func loadCalendar() async {
        guard !isSignedOut, supportsCalendar else { return }
        let targetGeneration = sessionGeneration
        let calendar = Calendar.current
        let center = calendar.startOfDay(for: calendarFocusDate)
        let from = calendar.date(byAdding: .day, value: -7, to: center)!
        let to = calendar.date(byAdding: .day, value: 28, to: center)!
        isLoadingCalendar = true
        defer { isLoadingCalendar = false }

        do {
            let loaded = try await service.listCalendarEvents(
                accountID: accountID, sessionGeneration: targetGeneration, from: from, to: to
            )
            guard !Task.isCancelled, !isSignedOut, sessionGeneration == targetGeneration else { return }
            calendarEvents = loaded.filter { $0.key.accountID == accountID }
            loadedCalendarRange = DateInterval(start: from, end: to)
            calendarErrorMessage = nil
            selectVisibleCalendarEvent()
            persistCacheIfConfigured()
        } catch {
            handleCalendarError(error, generation: targetGeneration)
        }
    }

    @discardableResult
    func respondToCalendarEvent(_ eventID: CalendarEventID, response: CalendarResponseStatus) -> Task<Bool, Never>? {
        guard !isSignedOut, canEditCalendar,
              let event = calendarEvents.first(where: { $0.eventID == eventID }),
              !event.isCancelled, event.responseStatus != .organizer, event.responseStatus != response
        else { return nil }

        let generation = sessionGeneration
        let taskID = UUID()
        let task = Task<Bool, Never> {
            defer { activeTasks[taskID] = nil }
            do {
                try await service.respondToCalendarEvent(
                    accountID: accountID, sessionGeneration: generation, eventID: eventID, response: response
                )
                guard !isSignedOut, sessionGeneration == generation else { return false }
                if let index = calendarEvents.firstIndex(where: { $0.eventID == eventID }) {
                    calendarEvents[index].responseStatus = response
                }
                calendarErrorMessage = nil
                persistCacheIfConfigured()
                return true
            } catch {
                handleCalendarError(error, generation: generation)
                return false
            }
        }
        activeTasks[taskID] = task
        return task
    }

    @discardableResult
    func createCalendarEvent(
        subject: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        location: String? = nil,
        attendeeEmails: [String] = [],
        notes: String = "",
        isOnlineMeeting: Bool = true
    ) async -> CalendarEvent? {
        guard !isSignedOut, canEditCalendar else { return nil }
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSubject.isEmpty else { return nil }

        let targetGeneration = sessionGeneration
        let request = CreateCalendarEventRequest(
            accountID: accountID,
            sessionGeneration: targetGeneration,
            subject: trimmedSubject,
            start: start,
            end: end,
            isAllDay: isAllDay,
            location: location,
            attendeeEmails: attendeeEmails,
            notes: notes,
            isOnlineMeeting: isOnlineMeeting
        )

        do {
            let created = try await service.createCalendarEvent(request)
            guard !isSignedOut, sessionGeneration == targetGeneration, created.key.accountID == accountID else { return nil }
            calendarEvents.append(created)
            calendarEvents.sort { ($0.start, $0.eventID.rawValue) < ($1.start, $1.eventID.rawValue) }
            calendarFocusDate = created.start
            selectCalendarEvent(created.eventID)
            calendarErrorMessage = nil
            persistCacheIfConfigured()
            return created
        } catch {
            handleCalendarError(error, generation: targetGeneration)
            return nil
        }
    }

    @discardableResult
    func deleteCalendarEvent(_ eventID: CalendarEventID) async -> Bool {
        guard !isSignedOut, canEditCalendar else { return false }
        let targetGeneration = sessionGeneration
        do {
            try await service.deleteCalendarEvent(
                accountID: accountID,
                sessionGeneration: targetGeneration,
                eventID: eventID
            )
            guard !isSignedOut, sessionGeneration == targetGeneration else { return false }
            calendarEvents.removeAll { $0.eventID == eventID }
            selectVisibleCalendarEvent()
            calendarErrorMessage = nil
            persistCacheIfConfigured()
            return true
        } catch {
            handleCalendarError(error, generation: targetGeneration)
            return false
        }
    }

    private func handleCalendarError(_ error: Error, generation: SessionGeneration) {
        guard !Task.isCancelled, !(error is CancellationError), !isSignedOut, generation == sessionGeneration else { return }
        calendarErrorMessage = error.localizedDescription
    }
}
