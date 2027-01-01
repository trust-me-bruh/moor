import EventKit
import SwiftUI
import Testing
@testable import Moor

/// The list of today's events. These use made-up events and never read the real calendars.
@MainActor
struct AgendaTests {
    /// Noon on a day without a change to or from daylight saving time.
    private let now = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 13, hour: 12))!

    private func at(_ hour: Double) -> Date { Calendar.current.startOfDay(for: now).addingTimeInterval(hour * 3600) }

    private func event(_ title: String, _ start: Double, _ end: Double, isAllDay: Bool = false) -> AgendaEvent {
        AgendaEvent(title: title, start: at(start), end: at(end), isAllDay: isAllDay)
    }

    @Test func putsAllDayEventsFirstAndTheRestInOrder() {
        let agenda = Agenda([event("Late", 15, 16), event("Early", 9, 10), event("Holiday", 0, 24, isAllDay: true)], now: now)
        #expect(agenda.events.map(\.title) == ["Holiday", "Early", "Late"])
    }

    @Test func keepsOnlyWhatIsOnToday() {
        let agenda = Agenda([event("Yesterday", -5, -4), event("Until midnight", -2, 0), event("Overnight", -2, 1),
                             event("Midnight reminder", 0, 0), event("Into tomorrow", 23, 26), event("Tomorrow", 24, 25)],
                            now: now)
        #expect(agenda.events.map(\.title) == ["Overnight", "Midnight reminder", "Into tomorrow"])
    }

    @Test func saysWhenAnEventIs() {
        let day = Agenda([], now: now).day
        let clock = { (hour: Double) in at(hour).formatted(date: .omitted, time: .shortened) }
        #expect(event("", 9, 10.5).time(on: day) == "\(clock(9)) – \(clock(10.5))")
        #expect(event("", 9, 9).time(on: day) == clock(9))
        #expect(event("", -2, 1).time(on: day) == "Until \(clock(1))")
        #expect(event("", 23, 26).time(on: day) == "\(clock(23)) – \(clock(26))")
        #expect(event("", 0, 24, isAllDay: true).time(on: day) == "All day")
        #expect(event("", -30, 30).time(on: day) == "All day")
    }

    @Test func aFullDayDropsWhatIsOverFirst() {
        let past = (0..<5).map { event("Past \($0)", Double($0), Double($0) + 1) }
        let next = (0..<10).map { event("Next \($0)", 13 + Double($0) / 2, 14 + Double($0) / 2) }
        let agenda = Agenda(past + next, now: now)
        #expect(agenda.shown.count == Agenda.limit)
        #expect(agenda.shown.map(\.title) == ["Past 3", "Past 4"] + next.map(\.title))
        // With nothing over, the last ones have to go.
        #expect(Agenda(next + next, now: now).shown == Array(Agenda(next + next, now: now).events.prefix(Agenda.limit)))
    }

    @Test func readsAnEventFromMacOS() {
        // Made in memory. Nothing is saved, and this needs no permission.
        let source = EKEvent(eventStore: EKEventStore())
        source.title = "Standup"
        source.startDate = at(9)
        source.endDate = at(10)
        let read = AgendaEvent(source)
        #expect(read?.title == "Standup")
        #expect(read?.start == at(9))
        #expect(read?.end == at(10))
        #expect(read?.isAllDay == false)
    }

    @Test func onlyTheWidgetsShowIt() {
        #expect(DockItem(kind: .clock).isWidget)
        #expect(DockItem(kind: .battery).isWidget)
        #expect(!app("Calendar").isWidget)
        #expect(!DockItem(kind: .divider).isWidget)
    }

    @Test func aLongTitleDoesNotMakeTheListWider() {
        func size(_ agenda: Agenda?) -> CGSize { NSHostingView(rootView: AgendaCard(agenda: agenda)).fittingSize }
        let short = size(Agenda([event("Standup", 9, 10)], now: now))
        #expect(size(Agenda([event(String(repeating: "Very long title ", count: 20), 9, 10)], now: now)) == short)
        #expect(short.width == 274)
        #expect(size(Agenda([], now: now)).height > 0)
        #expect(size(nil).width == 274, "The note about the permission")
    }
}
