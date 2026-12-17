import AppKit
import SwiftUI
import TeamsLiteCore

struct CalendarView: View {
    let coordinator: AppCoordinator
    @Bindable var workspace: AccountWorkspace

    @State private var isNewMeetingPresented = false
    @State private var pendingMeetingHandoff: MeetingHandoffRequest?
    private let hourHeight: CGFloat = 80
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
        .task(id: workspace.calendarWindow) {
            if workspace.supportsCalendar { await workspace.showCalendarWindow() }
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
            Text("Join “\(request.chatTitle)” as \(request.userDisplayName) in \(request.tenantName)?")
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            Text("Calendar")
                .font(.system(size: 16, weight: .bold))

            Button("Today") {
                workspace.calendarFocusDate = workspace.calendarToday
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

            DatePicker("Date", selection: $workspace.calendarFocusDate, displayedComponents: .date)
                .labelsHidden().datePickerStyle(.compact).fixedSize()

            Spacer()

            if workspace.isLoadingCalendar { ProgressView().controlSize(.small) }

            Picker("View", selection: $workspace.calendarViewMode) {
                ForEach(CalendarViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 216)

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
        if workspace.calendarViewMode == .week {
            weekGrid
        } else if workspace.visibleCalendarEvents.isEmpty {
            if !workspace.isLoadingCalendar { ContentUnavailableView("No meetings", systemImage: "calendar") }
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(workspace.visibleCalendarEvents) { event in
                        Button { workspace.selectCalendarEvent(event.eventID) } label: {
                            HStack(spacing: 12) {
                                Text(dateLabel(event))
                                    .font(.caption).foregroundStyle(.secondary)
                                    .frame(width: 150, alignment: .leading)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(event.subject).fontWeight(.semibold).strikethrough(event.isCancelled)
                                    Text(event.organizerName).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: event.responseStatus.symbolName)
                                    .foregroundStyle(event.responseStatus.tintColor)
                            }
                            .padding(12)
                            .background(workspace.selectedCalendarEventID == event.eventID ? TeamsPalette.brandTint : TeamsPalette.card,
                                        in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
        }
    }

    private func dateLabel(_ event: CalendarEvent) -> String {
        if event.isAllDay {
            let day = event.start.formatted(date: .abbreviated, time: .omitted)
            let last = event.end.addingTimeInterval(-1)
            if calendar.isDate(event.start, inSameDayAs: last) { return "\(day) · All day" }
            return "\(day) – \(last.formatted(date: .abbreviated, time: .omitted)) · All day"
        }
        let sameDay = calendar.isDate(event.start, inSameDayAs: event.end)
        return "\(event.start.formatted(date: .abbreviated, time: .shortened)) – \(event.end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened))"
    }

    private var weekGrid: some View {
        let monday = workspace.calendarWindow.start
        let days = (0..<5).map { calendar.date(byAdding: .day, value: $0, to: monday)! }
        let events = workspace.visibleCalendarEvents
        let now = workspace.calendarToday

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 48, height: 1)
                ForEach(days, id: \.self) { day in
                    let today = calendar.isDate(day, inSameDayAs: now)
                    Button {
                        workspace.calendarFocusDate = day
                        workspace.calendarViewMode = .day
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(day.formatted(.dateTime.day())).font(.title3)
                            Text(day.formatted(.dateTime.weekday(.wide))).font(.caption)
                        }
                        .fontWeight(today ? .bold : .regular)
                        .foregroundStyle(today ? TeamsPalette.brand : .primary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            if today { TeamsPalette.brand.frame(height: 3) }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Divider()
            if events.contains(where: \.isAllDay) {
                HStack(alignment: .top, spacing: 0) {
                    Text("All day").font(.caption).frame(width: 48)
                    ForEach(days, id: \.self) { day in
                        VStack {
                            ForEach(workspace.events(on: day).filter(\.isAllDay)) { event in
                                Button(event.subject) { workspace.selectCalendarEvent(event.eventID) }
                                    .lineLimit(1).controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 4)
                Divider()
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<24) { hour in
                            HStack(alignment: .top, spacing: 0) {
                                Text(String(format: "%02d", hour))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 48)
                                TeamsPalette.cardBorder.frame(height: 1)
                            }
                            .frame(height: hourHeight, alignment: .top)
                            .id(hour)
                        }
                    }
                    .overlay {
                        HStack(spacing: 0) {
                            Color.clear.frame(width: 48)
                            ForEach(days, id: \.self) { day in
                                dayColumn(day, events: events)
                            }
                        }
                    }
                }
                .onChange(of: workspace.calendarFocusDate, initial: true) {
                    let focus = workspace.calendarFocusDate
                    let hour = workspace.selectedCalendarEvent?.start == focus
                        ? calendar.component(.hour, from: focus)
                        : workspace.calendarWindow.contains(now) ? calendar.component(.hour, from: now) : 9
                    reader.scrollTo(max(0, hour - 2), anchor: .top)
                }
            }
        }
        .background(TeamsPalette.card)
    }

    private func dayColumn(_ day: Date, events: [CalendarEvent]) -> some View {
        GeometryReader { geometry in
            TeamsPalette.cardBorder.frame(width: 1)
            ForEach(CalendarBlock.layout(events, on: day)) { block in
                let width = geometry.size.width / CGFloat(block.laneCount)
                let height = CGFloat(block.endMinute - block.startMinute) * hourHeight / 60
                let event = block.event
                let selected = event.eventID == workspace.selectedCalendarEventID
                Button { workspace.selectCalendarEvent(event.eventID) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.subject).font(.caption.weight(.semibold)).strikethrough(event.isCancelled)
                            .lineLimit(height > 52 ? 2 : 1)
                        if height >= 34 {
                            Text(event.start.formatted(date: .omitted, time: .shortened))
                                .font(.caption2).lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .frame(width: max(1, width - 3), height: max(1, height - 2), alignment: .topLeading)
                    .foregroundStyle(selected ? .white : Color.primary)
                    .background(selected ? TeamsPalette.brand : TeamsPalette.brandTint)
                    .overlay(alignment: .leading) { TeamsPalette.brand.frame(width: 3) }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("\(event.subject) · \(dateLabel(event))")
                .offset(x: 2 + CGFloat(block.lane) * width, y: CGFloat(block.startMinute) * hourHeight / 60)
            }
            if calendar.isDateInToday(day) && !coordinator.isDemoAccount(workspace.accountID) {
                SwiftUI.TimelineView(.everyMinute) { context in
                    let minute = calendar.component(.hour, from: context.date) * 60 + calendar.component(.minute, from: context.date)
                    TeamsPalette.brand.frame(height: 1)
                        .overlay(alignment: .leading) { Circle().fill(TeamsPalette.brand).frame(width: 8, height: 8) }
                        .offset(y: CGFloat(minute) * hourHeight / 60)
                }
                .allowsHitTesting(false)
            }
        }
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
                        Label(dateLabel(event), systemImage: "clock")
                        if event.isCancelled { Text("Cancelled").foregroundStyle(.red) }
                        if let location = event.location, !location.isEmpty {
                            Label(location, systemImage: "mappin.and.ellipse")
                        }
                        Label("Organizer: \(event.organizerName)", systemImage: "person")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    if !event.isCancelled, let meetingURL = event.onlineMeetingURL,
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

                    if !event.isCancelled, event.responseStatus != .organizer {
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
                                    ProfileAvatar(workspace: workspace, userID: workspace.contactID(for: attendee.email),
                                                  name: attendee.name, size: 24)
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
            workspace.respondToCalendarEvent(eventID, response: status)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? TeamsPalette.brand : .secondary)
        .controlSize(.small)
        .disabled(!workspace.canEditCalendar || isSelected)
    }

    private func shiftFocus(by delta: Int) {
        let days = switch workspace.calendarViewMode {
        case .week: 7
        case .agenda: 14
        case .day: 1
        }
        workspace.calendarFocusDate = calendar.date(byAdding: .day, value: delta * days, to: workspace.calendarFocusDate)!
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
                    .onChange(of: start) { previous, next in
                        end = next.addingTimeInterval(end.timeIntervalSince(previous))
                    }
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
                            end: isAllDay ? Calendar.current.date(byAdding: .day, value: 1, to: end)! : end,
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
