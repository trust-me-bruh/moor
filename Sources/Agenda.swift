import AppKit
@preconcurrency import EventKit
import SwiftUI

/// The calendars of every account on this Mac, such as iCloud, Google and Exchange. macOS signs in and syncs them.
@MainActor
enum CalendarAccess {
    nonisolated static var canRead: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    /// macOS shows its own question only the first time, so later requests open System Settings instead.
    static func request() {
        guard EKEventStore.authorizationStatus(for: .event) == .notDetermined else {
            return PreviewAccess.openSettings("Privacy_Calendars")
        }
        // The answer is looked up when the list opens.
        Task {
            let store = EKEventStore()
            if #available(macOS 14, *) {
                _ = try? await store.requestFullAccessToEvents()
            } else {
                _ = try? await store.requestAccess(to: .event)
            }
        }
    }
}

/// One event on today's list.
struct AgendaEvent: Equatable {
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    /// The color of its calendar.
    var color = Color.accentColor

    func isOver(at now: Date) -> Bool { !isAllDay && end <= now }

    /// When it is, as seen from one day. It can begin the day before or go on into the next.
    func time(on day: DateInterval) -> String {
        if isAllDay || (start <= day.start && end >= day.end) { return "All day" }
        let clock = { (date: Date) in date.formatted(date: .omitted, time: .shortened) }
        if start < day.start { return "Until \(clock(end))" }
        return end > start ? "\(clock(start)) – \(clock(end))" : clock(start)
    }
}

extension AgendaEvent {
    /// Nil for a meeting that was called off or that the user declined.
    init?(_ event: EKEvent) {
        let answer = event.attendees?.first(where: \.isCurrentUser)?.participantStatus
        guard event.status != .canceled, answer != .declined else { return nil }
        self.init(title: event.title ?? "", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                  color: event.calendar.map { Color(nsColor: $0.color) } ?? .accentColor)
    }
}

/// Today's events, as they are when the list opens. Kept in memory only, and only while shown.
struct Agenda {
    static let limit = 12

    let now: Date
    let day: DateInterval
    /// All-day events first, then by time.
    let events: [AgendaEvent]

    init(_ events: [AgendaEvent], now: Date = Date()) {
        self.now = now
        let day = Self.day(of: now)
        self.day = day
        self.events = events
            .filter { $0.start < day.end && ($0.end > day.start || $0.start >= day.start) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    /// On a very full day, the ones that are over make room first.
    var shown: [AgendaEvent] {
        var shown = events
        while shown.count > Self.limit, let index = shown.firstIndex(where: { $0.isOver(at: now) }) {
            shown.remove(at: index)
        }
        return Array(shown.prefix(Self.limit))
    }

    /// Not always 24 hours, because of daylight saving time.
    private static func day(of date: Date) -> DateInterval {
        Calendar.current.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 0)
    }

    /// Nil without permission to read the calendars.
    static func read() async -> Agenda? {
        guard CalendarAccess.canRead else { return nil }
        // Asking macOS waits for the answer, which must not hold up the dock.
        return await Task.detached(priority: .userInitiated) {
            let store = EKEventStore(), now = Date(), today = day(of: now)
            let all = store.events(matching: store.predicateForEvents(withStart: today.start, end: today.end, calendars: nil))
            return Agenda(all.compactMap(AgendaEvent.init), now: now)
        }.value
    }
}

/// Opens today's events while the pointer rests on a widget.
struct AgendaOnHover: ViewModifier {
    let item: DockItem
    let previews: PreviewPopover
    @ViewState private var anchor = NSView()

    func body(content: Content) -> some View {
        content
            .background(TileAnchor(view: anchor))
            .onHover { if $0 { previews.pointerEntered(item, at: anchor) } else { previews.pointerLeft(anchor) } }
    }
}

/// Today's events, or what is needed before there can be any.
struct AgendaCard: View {
    /// Nil without permission to read the calendars.
    let agenda: Agenda?
    var onAllow: () -> Void = {}

    var body: some View {
        Group {
            if let agenda { list(agenda) } else { permissionNote }
        }
        .frame(width: 250, alignment: .leading)
        .padding(12)
        .fixedSize()
    }

    private func list(_ agenda: Agenda) -> some View {
        let shown = agenda.shown
        return VStack(alignment: .leading, spacing: 8) {
            Text(agenda.now, format: .dateTime.weekday(.wide).month(.wide).day()).font(.headline)
            if shown.isEmpty { Text("No events today").font(.callout).foregroundStyle(.secondary) }
            // The same event can be in two calendars, so only its place on the list tells it apart.
            ForEach(shown.indices, id: \.self) { index in
                row(shown[index], in: agenda)
            }
            if agenda.events.count > shown.count {
                Text("And \(agenda.events.count - shown.count) more").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ event: AgendaEvent, in agenda: Agenda) -> some View {
        HStack(spacing: 8) {
            Capsule().fill(event.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title.isEmpty ? "Untitled event" : event.title).font(.callout).lineLimit(1)
                Text(event.time(on: agenda.day)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .opacity(event.isOver(at: agenda.now) ? 0.5 : 1)
        .help(event.title)
        .accessibilityElement(children: .combine)
    }

    private var permissionNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Allow Moor full access under Calendars to see today's events here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow…", action: onAllow).controlSize(.small)
        }
    }
}
