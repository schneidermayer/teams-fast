import Foundation

public extension AccountWorkspace {
    var selectedCalendarEvent: CalendarEvent? {
        guard let selectedCalendarEventID else { return nil }
        return calendarEvents.first { $0.eventID == selectedCalendarEventID }
    }

    var upcomingEvents: [CalendarEvent] {
        let anchor = isDemoService ? DemoFixtures.baseDate : Date()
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
    }

    func loadCalendar(around anchorDate: Date? = nil) async {
        guard !isSignedOut, supportsCalendar else { return }
        let targetGeneration = sessionGeneration
        let center = anchorDate ?? calendarFocusDate
        let from = center.addingTimeInterval(-7 * 86_400)
        let to = center.addingTimeInterval(30 * 86_400)

        isLoadingCalendar = true
        defer { isLoadingCalendar = false }

        do {
            let loaded = try await service.listCalendarEvents(
                accountID: accountID,
                sessionGeneration: targetGeneration,
                from: from,
                to: to
            )
            guard !Task.isCancelled, !isSignedOut, sessionGeneration == targetGeneration else { return }
            calendarEvents = loaded.filter { $0.key.accountID == accountID }
            calendarLoaded = true
            calendarErrorMessage = nil
            if selectedCalendarEvent == nil {
                selectedCalendarEventID = calendarEvents.first?.eventID
            }
            persistCacheIfConfigured()
        } catch {
            handleCalendarError(error, generation: targetGeneration)
        }
    }

    @discardableResult
    func respondToCalendarEvent(
        _ eventID: CalendarEventID,
        response: CalendarResponseStatus
    ) -> Task<Bool, Never>? {
        guard !isSignedOut, canEditCalendar,
              let index = calendarEvents.firstIndex(where: { $0.eventID == eventID })
        else { return nil }

        let targetGeneration = sessionGeneration
        let previousStatus = calendarEvents[index].responseStatus
        calendarEvents[index].responseStatus = response

        let taskID = UUID()
        let task = Task<Bool, Never> { [weak self] in
            guard let self else { return false }
            defer { self.activeTasks[taskID] = nil }
            do {
                let updated = try await self.service.respondToCalendarEvent(
                    accountID: self.accountID,
                    sessionGeneration: targetGeneration,
                    eventID: eventID,
                    response: response
                )
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration,
                      updated.key.accountID == self.accountID, updated.eventID == eventID else { return false }
                if let idx = self.calendarEvents.firstIndex(where: { $0.eventID == eventID }) {
                    self.calendarEvents[idx] = updated
                }
                self.calendarErrorMessage = nil
                self.persistCacheIfConfigured()
                return true
            } catch is CancellationError {
                return false
            } catch {
                guard !self.isSignedOut, self.sessionGeneration == targetGeneration else { return false }
                if let idx = self.calendarEvents.firstIndex(where: { $0.eventID == eventID }) {
                    self.calendarEvents[idx].responseStatus = previousStatus
                }
                self.handleCalendarError(error, generation: targetGeneration)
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
            end: max(end, start.addingTimeInterval(15 * 60)),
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
            selectedCalendarEventID = created.eventID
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
            if selectedCalendarEventID == eventID {
                selectedCalendarEventID = calendarEvents.first?.eventID
            }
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
