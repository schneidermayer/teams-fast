import AppKit
import SwiftUI
import TeamsLiteCore

struct CalendarView: View {
    let coordinator: AppCoordinator
    let workspace: AccountWorkspace

    @State private var isNewMeetingPresented = false
    @State private var pendingMeetingHandoff: MeetingHandoffRequest?
    @State private var lastFocusDate: Date?
    @State private var pendingDeletion: CalendarEvent?

    private let calendar = Calendar.current

    var body: some View {
        VStack(spacing: 0) {
            headerToolbar

            Divider()

            if !workspace.supportsCalendar {
                ContentUnavailableView(
                    "Calendar Not Enabled",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("Reconnect this account with Calendar access (Calendars.Read or Calendars.ReadWrite) to view and manage meetings.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if let error = workspace.calendarErrorMessage {
                    HStack {
                        Text(error).font(.callout).textSelection(.enabled)
                        Spacer()
                        Button("Retry") { Task { await workspace.loadCalendar() } }
                            .disabled(workspace.isLoadingCalendar)
                    }
                    .padding(10)
                }
                HStack(spacing: 0) {
                    calendarBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Divider()

                    eventInspector
                        .frame(width: 330)
                        .background(TeamsPalette.card)
                }
            }
        }
        .background(TeamsPalette.canvas)
        .task(id: workspace.calendarFocusDate) {
            let changed = lastFocusDate != nil && lastFocusDate != workspace.calendarFocusDate
            lastFocusDate = workspace.calendarFocusDate
            if changed || (!workspace.calendarLoaded && !workspace.isLoadingCalendar) {
                await workspace.loadCalendar()
            }
        }
        .sheet(isPresented: $isNewMeetingPresented) {
            NewCalendarEventSheet(workspace: workspace)
        }
        .confirmationDialog(
            "Delete meeting?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { event in
            Button("Delete", role: .destructive) {
                Task { await workspace.deleteCalendarEvent(event.eventID) }
            }
        } message: { event in
            Text("Delete “\(event.subject)” from \(workspace.profile.displayName)? If you organized the meeting, attendees will receive a cancellation.")
        }
        .alert(
            "Open Meeting in Browser",
            isPresented: Binding(
                get: { pendingMeetingHandoff != nil },
                set: { if !$0 { pendingMeetingHandoff = nil } }
            ),
            presenting: pendingMeetingHandoff
        ) { request in
            Button("Open in Browser") {
                NSWorkspace.shared.open(request.url)
                pendingMeetingHandoff = nil
            }
            Button("Cancel", role: .cancel) { pendingMeetingHandoff = nil }
        } message: { request in
            Text("Hand off this meeting link to your default browser for \(request.accountDisplayName) (\(request.userDisplayName) · \(request.tenantName))?\n\n\(request.url.absoluteString)")
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            Text("Calendar")
                .font(.system(size: 16, weight: .bold))

            Button("Today") {
                workspace.calendarFocusDate = coordinator.isDemoAccount(workspace.accountID)
                    ? DemoFixtures.baseDate
                    : Date()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            HStack(spacing: 2) {
                Button { shiftFocus(by: -1) } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Previous")

                Button { shiftFocus(by: 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Next")
            }

            Text(dateRangeTitle)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer()

            if workspace.isLoadingCalendar { ProgressView().controlSize(.small) }

            Picker("View", selection: Binding(
                get: { workspace.calendarViewMode },
                set: { workspace.calendarViewMode = $0 }
            )) {
                ForEach(CalendarViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)

            Button {
                isNewMeetingPresented = true
            } label: {
                Label("New meeting", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(TeamsPalette.brand)
            .controlSize(.small)
            .disabled(!workspace.canEditCalendar)
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
        .background(TeamsPalette.card)
    }

    @ViewBuilder
    private var calendarBody: some View {
        switch workspace.calendarViewMode {
        case .week:
            weekGridView
        case .day:
            dayListView(for: workspace.calendarFocusDate)
        case .agenda:
            agendaView
        }
    }

    private var weekDays: [Date] {
        let anchor = calendar.startOfDay(for: workspace.calendarFocusDate)
        let weekday = calendar.component(.weekday, from: anchor)
        // Monday-first work week (Mon–Fri)
        let daysFromMonday = (weekday + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysFromMonday, to: anchor) ?? anchor
        return (0..<5).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    private var weekGridView: some View {
        let days = weekDays
        let startHour = 8
        let endHour = 19
        let hourHeight: CGFloat = 56

        return VStack(spacing: 0) {
            // Day column headers
            HStack(spacing: 0) {
                Color.clear.frame(width: 54, height: 1)
                ForEach(days, id: \.self) { day in
                    let isToday = calendar.isDate(day, inSameDayAs: workspace.calendarFocusDate)
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isToday ? TeamsPalette.brand : .secondary)
                        Text(day.formatted(.dateTime.day()))
                            .font(.system(size: 16, weight: isToday ? .bold : .semibold))
                            .foregroundStyle(isToday ? .white : .primary)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(isToday ? TeamsPalette.brand : Color.clear))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
            .background(TeamsPalette.card)

            Divider()

            if days.contains(where: { workspace.events(on: $0).contains(where: \.isAllDay) }) {
                HStack(alignment: .top, spacing: 0) {
                    Text("All day").font(.caption).frame(width: 54)
                    ForEach(days, id: \.self) { day in
                        VStack {
                            ForEach(workspace.events(on: day).filter(\.isAllDay)) { event in
                                Button(event.subject) { workspace.selectCalendarEvent(event.eventID) }
                                    .lineLimit(1)
                                    .controlSize(.small)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 10)
                Divider()
            }

            ScrollView {
                ZStack(alignment: .topLeading) {
                    // Hour grid lines
                    VStack(spacing: 0) {
                        ForEach(startHour..<endHour, id: \.self) { hour in
                            HStack(alignment: .top, spacing: 0) {
                                Text(String(format: "%02d:00", hour))
                                    .font(.system(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .frame(width: 48, alignment: .trailing)
                                    .padding(.trailing, 6)
                                    .offset(y: -6)

                                Rectangle()
                                    .fill(Color.primary.opacity(0.07))
                                    .frame(height: 1)
                            }
                            .frame(height: hourHeight, alignment: .top)
                        }
                    }

                    // Day columns with positioned event blocks
                    HStack(alignment: .top, spacing: 0) {
                        Color.clear.frame(width: 54)
                        ForEach(days, id: \.self) { day in
                            let dayEvents = workspace.events(on: day, calendar: calendar)
                            ZStack(alignment: .topLeading) {
                                Rectangle()
                                    .fill(Color.clear)
                                    .overlay(alignment: .leading) {
                                        Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 1)
                                    }

                                ForEach(dayEvents.filter { !$0.isAllDay }) { event in
                                    eventBlock(event, startHour: startHour, hourHeight: hourHeight)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: CGFloat(endHour - startHour) * hourHeight, alignment: .topLeading)
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.trailing, 10)
            }
        }
    }

    private func eventBlock(_ event: CalendarEvent, startHour: Int, hourHeight: CGFloat) -> some View {
        let comps = calendar.dateComponents([.hour, .minute], from: event.start)
        let startMinutes = Double((comps.hour ?? startHour) * 60 + (comps.minute ?? 0) - startHour * 60)
        let topOffset = max(0, CGFloat(startMinutes / 60.0) * hourHeight)
        let blockHeight = max(34, CGFloat(Double(max(30, event.durationMinutes)) / 60.0) * hourHeight - 3)
        let isSelected = workspace.selectedCalendarEventID == event.eventID

        return Button {
            workspace.selectCalendarEvent(event.eventID)
        } label: {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(TeamsPalette.brand)
                    .frame(width: 3.5)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(event.subject)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if event.onlineMeetingURL != nil {
                            Image(systemName: "video.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(TeamsPalette.brand)
                        }
                    }
                    Text("\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: blockHeight, maxHeight: blockHeight, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected ? TeamsPalette.brandTint : TeamsPalette.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isSelected ? TeamsPalette.brand : TeamsPalette.cardBorder, lineWidth: isSelected ? 1.5 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .offset(y: topOffset)
    }

    private func dayListView(for day: Date) -> some View {
        let dayEvents = workspace.events(on: day, calendar: calendar)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if dayEvents.isEmpty {
                    ContentUnavailableView(
                        "No Meetings",
                        systemImage: "calendar",
                        description: Text("No events scheduled for \(day.formatted(date: .complete, time: .omitted)).")
                    )
                    .padding(.top, 60)
                } else {
                    ForEach(dayEvents) { event in
                        agendaRow(event)
                    }
                }
            }
            .padding(16)
        }
    }

    private var agendaView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if workspace.calendarEvents.isEmpty {
                    ContentUnavailableView(
                        "No Scheduled Events",
                        systemImage: "calendar",
                        description: Text("Create a meeting or refresh to load events.")
                    )
                    .padding(.top, 60)
                } else {
                    ForEach(workspace.calendarEvents) { event in
                        agendaRow(event)
                    }
                }
            }
            .padding(16)
        }
    }

    private func agendaRow(_ event: CalendarEvent) -> some View {
        let isSelected = workspace.selectedCalendarEventID == event.eventID
        return Button {
            workspace.selectCalendarEvent(event.eventID)
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(TeamsPalette.brand)
                    .frame(width: 4, height: 42)

                VStack(alignment: .leading, spacing: 2) {
                    Text(event.start.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(event.durationMinutes) min")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(width: 112, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    Text(event.subject)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(event.organizerName)\(event.location.map { " · \($0)" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: event.responseStatus.symbolName)
                    .foregroundStyle(event.responseStatus.tintColor)
            }
            .padding(12)
            .background(isSelected ? TeamsPalette.brandTint : TeamsPalette.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? TeamsPalette.brand : TeamsPalette.cardBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var eventInspector: some View {
        if let event = workspace.selectedCalendarEvent {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top) {
                        Text(event.subject)
                            .font(.system(size: 16, weight: .bold))
                        Spacer()
                        if workspace.canEditCalendar {
                            Button(role: .destructive) {
                                pendingDeletion = event
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Delete event")
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Label(
                            "\(event.start.formatted(date: .abbreviated, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))",
                            systemImage: "clock"
                        )
                        if let location = event.location, !location.isEmpty {
                            Label(location, systemImage: "mappin.and.ellipse")
                        }
                        Label("Organizer: \(event.organizerName)", systemImage: "person")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    if let meetingURL = event.onlineMeetingURL,
                       MeetingHandoff.isPermittedMeetingURL(meetingURL)
                    {
                        Button {
                            pendingMeetingHandoff = coordinator.meetingHandoffRequest(
                                for: meetingURL,
                                title: event.subject,
                                workspace: workspace
                            )
                        } label: {
                            Label("Join meeting · \(workspace.profile.displayName)", systemImage: "video.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TeamsPalette.brand)
                        .controlSize(.regular)
                    }

                    if event.responseStatus != .organizer {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("RSVP")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 6) {
                                rsvpButton("Accept", status: .accepted, current: event.responseStatus, eventID: event.eventID)
                                rsvpButton("Tentative", status: .tentative, current: event.responseStatus, eventID: event.eventID)
                                rsvpButton("Decline", status: .declined, current: event.responseStatus, eventID: event.eventID)
                            }
                        }
                    }

                    if !event.bodyPreview.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Details")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            Text(event.bodyPreview)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                    }

                    if !event.attendees.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Attendees (\(event.attendees.count))")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(.secondary)
                            ForEach(event.attendees, id: \.email) { attendee in
                                HStack(spacing: 8) {
                                    AvatarBadgeView(name: attendee.name, size: 24, tint: TeamsPalette.brand)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(attendee.name)
                                            .font(.callout)
                                            .lineLimit(1)
                                        Text(attendee.status.label)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: attendee.status.symbolName)
                                        .font(.caption)
                                        .foregroundStyle(attendee.status.tintColor)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
        } else {
            ContentUnavailableView(
                "Select an Event",
                systemImage: "calendar",
                description: Text("Choose a meeting to view attendees, RSVP, or join.")
            )
        }
    }

    private func rsvpButton(
        _ title: String,
        status: CalendarResponseStatus,
        current: CalendarResponseStatus,
        eventID: CalendarEventID
    ) -> some View {
        let isSelected = current == status
        return Button(title) {
            _ = workspace.respondToCalendarEvent(eventID, response: status)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? TeamsPalette.brand : .secondary)
        .controlSize(.small)
        .disabled(!workspace.canEditCalendar)
    }

    private func shiftFocus(by delta: Int) {
        let component: Calendar.Component = workspace.calendarViewMode == .week ? .weekOfYear : .day
        if let next = calendar.date(byAdding: component, value: delta, to: workspace.calendarFocusDate) {
            workspace.calendarFocusDate = next
        }
    }

    private var dateRangeTitle: String {
        switch workspace.calendarViewMode {
        case .week:
            guard let first = weekDays.first, let last = weekDays.last else { return "" }
            return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
        case .day:
            return workspace.calendarFocusDate.formatted(date: .complete, time: .omitted)
        case .agenda:
            return "Upcoming Schedule"
        }
    }
}

private struct NewCalendarEventSheet: View {
    let workspace: AccountWorkspace
    @Environment(\.dismiss) private var dismiss

    @State private var subject = ""
    @State private var start: Date
    @State private var end: Date
    @State private var isAllDay = false
    @State private var location = ""
    @State private var attendees = ""
    @State private var notes = ""
    @State private var isOnlineMeeting = true
    @State private var isSaving = false
    @State private var saveError: String?

    init(workspace: AccountWorkspace) {
        self.workspace = workspace
        let base = workspace.calendarFocusDate.addingTimeInterval(3600)
        _start = State(initialValue: base)
        _end = State(initialValue: base.addingTimeInterval(1800))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("New Meeting")
                    .font(.title3.weight(.semibold))
                Spacer()
                Text("\(workspace.profile.userDisplayName) · \(workspace.profile.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Form {
                TextField("Title", text: $subject)
                Toggle("All day", isOn: $isAllDay)
                DatePicker("Starts", selection: $start, displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute])
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute])
                TextField("Attendees (comma-separated emails)", text: $attendees)
                TextField("Location", text: $location)
                Toggle("Teams online meeting", isOn: $isOnlineMeeting)
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(3...5)
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            if let saveError {
                Text(saveError).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button("Save") {
                    guard !isSaving else { return }
                    isSaving = true
                    saveError = nil
                    Task { @MainActor in
                        let emails = attendees.split(whereSeparator: { $0 == "," || $0 == ";" })
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        let created = await workspace.createCalendarEvent(
                            subject: subject,
                            start: start,
                            end: end,
                            isAllDay: isAllDay,
                            location: location.isEmpty ? nil : location,
                            attendeeEmails: emails,
                            notes: notes,
                            isOnlineMeeting: isOnlineMeeting
                        )
                        isSaving = false
                        if created != nil { dismiss() }
                        else { saveError = workspace.calendarErrorMessage ?? "Could not save the meeting." }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(TeamsPalette.brand)
                .keyboardShortcut(.defaultAction)
                .disabled(!workspace.canEditCalendar || subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled(isSaving)
    }
}
