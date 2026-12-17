import Foundation
import Testing
@testable import TeamsLiteCore

@Suite("Calendar")
struct CalendarTests {
    @Test("Overlapping meetings share the column and overnight meetings stop at the day boundary")
    func weekGrid() throws {
        let day = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        func meeting(_ start: Int, _ end: Int, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(
                key: CalendarEventKey(accountID: AccountID("A"), eventID: CalendarEventID(String(start))),
                subject: "Review", start: day.addingTimeInterval(Double(start * 60)),
                end: day.addingTimeInterval(Double(end * 60)), isAllDay: allDay, organizerName: "Mina"
            )
        }
        let blocks = CalendarBlock.layout([
            meeting(-30, 60), meeting(0, 1440, allDay: true), meeting(30, 45),
            meeting(60, 65), meeting(1430, 1490)
        ], on: day)
        #expect(blocks.map(\.startMinute) == [0, 30, 60, 1430])
        #expect(blocks.map(\.endMinute) == [60, 45, 75, 1440])
        #expect(blocks.map(\.lane) == [0, 1, 0, 0])
        #expect(blocks.map(\.laneCount) == [2, 2, 1, 1])
    }

    @Test("Opening another day selects a visible event and reuses the loaded calendar range")
    @MainActor
    func calendarNavigation() async throws {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let coordinator = AppCoordinator(credentialStore: InMemoryCredentialStore())
        let monday = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9)))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let events = [0, 1, 5].map { offset in
                let start = monday.addingTimeInterval(Double(offset * 86400))
                let end = start.addingTimeInterval(1800)
                return """
                {"id":"\(offset)","start":{"dateTime":"\(start.ISO8601Format())"},"end":{"dateTime":"\(end.ISO8601Format())"}}
                """
            }
            return (Data("{\"value\":[\(events.joined(separator: ","))]}".utf8),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let workspace = try coordinator.connectGraphAccount(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: profile.tenantID.rawValue, scopes: ["Calendars.Read"]),
            credentials: StoredAccountCredentials(
                accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "token"
            ), transport: transport
        )
        workspace.calendarViewMode = .day
        workspace.calendarFocusDate = monday.addingTimeInterval(86400)
        await workspace.showCalendarWindow()
        #expect(workspace.selectedCalendarEventID == CalendarEventID("1"))
        workspace.calendarViewMode = .week
        workspace.selectCalendarEvent(CalendarEventID("5"))
        await workspace.showCalendarWindow()
        #expect(workspace.calendarViewMode == .day)
        #expect(workspace.selectedCalendarEventID == CalendarEventID("5"))
        #expect(transport.recordedRequests().count == 1)
    }

    @Test("Colliding evt-standup events stay strictly isolated across Cedar and Harbor", arguments: [false, true])
    @MainActor
    func calendarIsolationWithCollidingIDs(sameTenant: Bool) async throws {
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(sameTenant: sameTenant)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let standup = CalendarEventID("evt-standup")

        let cedarEvent = try #require(cedar.calendarEvents.first { $0.eventID == standup })
        let harborEvent = try #require(harbor.calendarEvents.first { $0.eventID == standup })
        #expect(cedarEvent.subject.contains("[Cedar]"))
        #expect(harborEvent.subject.contains("[Harbor]"))
        #expect(cedarEvent.key.accountID != harborEvent.key.accountID)

        #expect(coordinator.openCalendarEvent(
            accountID: harbor.accountID,
            sessionGeneration: harbor.sessionGeneration,
            eventID: standup
        ))
        #expect(coordinator.selectedAccountID == harbor.accountID)
        #expect(harbor.activeSection == .calendar)
        #expect(harbor.selectedCalendarEventID == standup)

        #expect(!coordinator.openCalendarEvent(
            accountID: harbor.accountID,
            sessionGeneration: harbor.sessionGeneration.next(),
            eventID: standup
        ))
    }

    @Test("RSVP, creation and deletion affect only the chosen account and preserve state on failure")
    @MainActor
    func rsvpUpdateRollbackAndCreateDelete() async throws {
        let (coordinator, services) = AppCoordinator.makeDemoCoordinator()
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let harbor = try #require(coordinator.orderedWorkspaces.last)
        let cedarService = try #require(services[cedar.accountID])
        let standup = CalendarEventID("evt-standup")

        let ok = await cedar.respondToCalendarEvent(standup, response: .declined)?.value
        #expect(ok == true)
        #expect(cedar.calendarEvents.first { $0.eventID == standup }?.responseStatus == .declined)
        #expect(harbor.calendarEvents.first { $0.eventID == standup }?.responseStatus == .accepted)

        await cedarService.setFailNextCalendarMutationOnce(reason: "Calendar offline")
        let failed = await cedar.respondToCalendarEvent(standup, response: .accepted)?.value
        #expect(failed == false)
        #expect(cedar.calendarEvents.first { $0.eventID == standup }?.responseStatus == .declined)
        #expect(cedar.calendarErrorMessage == "Calendar offline")

        let start = DemoFixtures.baseDate.addingTimeInterval(6 * 3600)
        let created = await cedar.createCalendarEvent(
            subject: "Cedar Planning",
            start: start,
            end: start.addingTimeInterval(1800),
            location: "Room 4",
            attendeeEmails: ["elena@northwind.example"],
            notes: "Agenda",
            isOnlineMeeting: true
        )
        let createdEvent = try #require(created)
        #expect(cedar.calendarEvents.contains { $0.eventID == createdEvent.eventID })
        #expect(!harbor.calendarEvents.contains { $0.eventID == createdEvent.eventID })

        let url = try #require(createdEvent.onlineMeetingURL)
        let handoff = coordinator.meetingHandoffRequest(for: url, title: createdEvent.subject, workspace: cedar)
        #expect(handoff?.accountID == cedar.accountID)
        #expect(handoff?.chatTitle == "Cedar Planning")

        #expect(await cedar.deleteCalendarEvent(createdEvent.eventID) == true)
        #expect(!cedar.calendarEvents.contains { $0.eventID == createdEvent.eventID })
    }

    @Test("GraphCalendar endpoints parse /me/calendarView, RSVP, create/delete, and enforce read-only")
    func graphCalendarEndpointsAndScopes() async throws {
        let store = InMemoryCredentialStore()
        let profile = AccountProfile(
            id: AccountID("acct-gcal"),
            displayName: "Contoso",
            userDisplayName: "Mina Patel",
            userID: UserID("u-mina"),
            tenantID: TenantID("t-c"),
            tenantName: "Contoso",
            badgeTone: .cobalt
        )
        try store.save(StoredAccountCredentials(
            accountID: profile.id,
            tenantID: profile.tenantID,
            userID: profile.userID,
            accessToken: "tok-cal"
        ))

        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let method = request.httpMethod ?? "GET"
            let eventJSON = """
            {
              "id": "g-evt-1",
              "subject": "Quarterly Review",
              "start": { "dateTime": "2026-12-14T10:00:00", "timeZone": "UTC" },
              "end": { "dateTime": "2026-12-14T11:00:00", "timeZone": "UTC" },
              "isAllDay": false,
              "location": { "displayName": "Teams" },
              "organizer": { "emailAddress": { "name": "Elena", "address": "elena@contoso.example" } },
              "attendees": [{ "emailAddress": { "name": "Mina", "address": "mina@contoso.example" }, "status": { "response": "accepted" } }],
              "bodyPreview": "Review roadmap",
              "onlineMeeting": { "joinUrl": "https://teams.microsoft.com/l/meetup-join/q-review" },
              "responseStatus": { "response": "accepted" },
              "isCancelled": false
            }
            """
            if url.path.hasSuffix("/me/calendarView") {
                #expect(request.value(forHTTPHeaderField: "Prefer") == "outlook.timezone=\"UTC\"")
                return (Data("{\"value\":[\(eventJSON)]}".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            } else if url.path.hasSuffix("/accept") {
                #expect(method == "POST")
                return (Data(), HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!)
            } else if method == "DELETE" {
                return (Data(), HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!)
            } else {
                return (Data(eventJSON.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        }

        let chatOnly = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read"], allowSend: false),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        #expect(!chatOnly.supportsCalendar)

        let readOnlyCal = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read", "Calendars.Read"], allowSend: false),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        #expect(readOnlyCal.supportsCalendar)
        let events = try await readOnlyCal.listCalendarEvents(
            accountID: profile.id,
            sessionGeneration: SessionGeneration(1),
            from: DemoFixtures.baseDate,
            to: DemoFixtures.baseDate.addingTimeInterval(86_400)
        )
        #expect(events.count == 1)
        #expect(events.first?.subject == "Quarterly Review")
        #expect(events.first?.onlineMeetingURL?.absoluteString == "https://teams.microsoft.com/l/meetup-join/q-review")

        await #expect(throws: ChatServiceError.self) {
            _ = try await readOnlyCal.respondToCalendarEvent(accountID: profile.id, sessionGeneration: SessionGeneration(1), eventID: CalendarEventID("g-evt-1"), response: .accepted)
        }

        let writableCal = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t-c", scopes: ["Chat.Read", "Calendars.ReadWrite"], allowSend: true),
            tokenProvider: CredentialStoreTokenProvider(store: store),
            transport: transport
        )
        try await writableCal.respondToCalendarEvent(
            accountID: profile.id,
            sessionGeneration: SessionGeneration(1),
            eventID: CalendarEventID("g-evt-1"),
            response: .accepted
        )
        #expect(transport.recordedRequests().map(\.httpMethod) == ["GET", "POST"])

        let created = try await writableCal.createCalendarEvent(CreateCalendarEventRequest(
            accountID: profile.id,
            sessionGeneration: SessionGeneration(1),
            subject: "Quarterly Review",
            start: DemoFixtures.baseDate,
            end: DemoFixtures.baseDate.addingTimeInterval(3600)
        ))
        #expect(created.eventID == CalendarEventID("g-evt-1"))

        try await writableCal.deleteCalendarEvent(
            accountID: profile.id,
            sessionGeneration: SessionGeneration(1),
            eventID: CalendarEventID("g-evt-1")
        )
    }

    @Test("Calendar pages retain UTC preference and an all-day Teams meeting uses exclusive midnight dates")
    func graphCalendarPaginationAndAllDayMeeting() async throws {
        let profile = DemoFixtures.makeDemoPair().cedar.profile
        let store = InMemoryCredentialStore()
        try store.save(StoredAccountCredentials(
            accountID: profile.id, tenantID: profile.tenantID, userID: profile.userID, accessToken: "token"
        ))
        let calendar = Calendar.current
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9)))
        let transport = MockHTTPTransport { request in
            let url = try #require(request.url)
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if request.httpMethod == "POST" {
                let body = try #require(request.httpBody)
                let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
                #expect(payload["onlineMeetingProvider"] as? String == "teamsForBusiness")
                #expect((payload["start"] as? [String: String])?["dateTime"] == "2026-12-18T00:00:00")
                #expect((payload["end"] as? [String: String])?["dateTime"] == "2026-12-19T00:00:00")
                let json = #"{"id":"all-day","isAllDay":true,"start":{"dateTime":"2026-12-18T00:00:00.0000000"},"end":{"dateTime":"2026-12-19T00:00:00.0000000"}}"#
                return (Data(json.utf8), response)
            }
            #expect(request.value(forHTTPHeaderField: "Prefer") == "outlook.timezone=\"UTC\"")
            let json = url.query == "page=2"
                ? #"{"value":[{"id":"second"}]}"#
                : #"{"value":[{"id":"first"}],"@odata.nextLink":"https://graph.microsoft.com/v1.0/me/calendarView?page=2"}"#
            return (Data(json.utf8), response)
        }
        let service = GraphChatService(
            profile: profile,
            configuration: GraphClientConfiguration(clientID: "c", tenantID: "t", scopes: ["Calendars.ReadWrite"], allowSend: true),
            tokenProvider: CredentialStoreTokenProvider(store: store), transport: transport
        )
        let events = try await service.listCalendarEvents(
            accountID: profile.id, sessionGeneration: SessionGeneration(1), from: date, to: date.addingTimeInterval(3600)
        )
        #expect(events.map(\.eventID.rawValue) == ["first", "second"])
        let created = try await service.createCalendarEvent(CreateCalendarEventRequest(
            accountID: profile.id, sessionGeneration: SessionGeneration(1), subject: "Away",
            start: date, end: date.addingTimeInterval(3600), isAllDay: true
        ))
        #expect(created.start == calendar.startOfDay(for: date))
        #expect(created.end == calendar.date(byAdding: .day, value: 1, to: created.start))
    }

    @Test("Calendar events persist in per-account cache and are wiped on account removal")
    @MainActor
    func calendarCachePersistenceAndCleanup() async throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = FileAccountCacheStore(baseDirectory: tempDir, now: { DemoFixtures.baseDate })
        let (coordinator, _) = AppCoordinator.makeDemoCoordinator(cacheStore: cache)
        await coordinator.loadAll()

        let cedar = try #require(coordinator.orderedWorkspaces.first)
        let cached = try #require(try cache.load(for: cedar.accountID, expectedGeneration: cedar.sessionGeneration))
        #expect(!cached.calendarEvents.isEmpty)
        #expect(cached.calendarEvents.allSatisfy { $0.key.accountID == cedar.accountID })

        coordinator.removeAccount(cedar.accountID)
        #expect(try cache.load(for: cedar.accountID, expectedGeneration: cedar.sessionGeneration) == nil)
    }
}
