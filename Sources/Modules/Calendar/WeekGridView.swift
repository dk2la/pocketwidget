import AppKit
import SwiftUI

/// "Week by hours": Google-Calendar-style day columns over 24 scrolling
/// hours. Seven Monday-first columns in a wide panel, one in a narrow one;
/// the arrows, a click on the title (back to today) and a horizontal
/// trackpad swipe move by the column count. Placement comes from
/// `WeekGridLayout`; this view only draws it.
///
/// Events are read through `service.shownEvents(forDay:)`, the same
/// per-day view the other modes show, so hidden calendars and the header's
/// source switcher apply here too.
struct WeekGridView: View {
    var service: CalendarService
    /// Called with the start of the tapped empty hour slot (the module
    /// opens the new-event form there). Nil leaves empty slots inert.
    var onSlotTap: ((Date) -> Void)?

    @State private var now = Date()
    @State private var nowTimer: CalendarRefreshTimer?
    @State private var swipe = WeekGridSwipe()

    private var calendar: Calendar { service.calendar }

    static let hourHeight: CGFloat = 44
    static let labelWidth: CGFloat = 38
    private static let columnGap: CGFloat = 2

    var body: some View {
        GeometryReader { geometry in
            let columns = WeekGridLayout.Columns(width: geometry.size.width)
            let days = WeekGridLayout.shownDays(around: service.selectedDay, columns: columns, calendar: calendar)
            let layout = WeekGridLayout(events: events(on: days), days: days, calendar: calendar, now: now)
            let columnWidth = max(0, (geometry.size.width - Self.labelWidth) / CGFloat(max(days.count, 1)))
            VStack(alignment: .leading, spacing: 8) {
                navigation(columns: columns, days: days)
                columnHeads(layout, columnWidth: columnWidth)
                if layout.days.contains(where: { !$0.allDay.isEmpty }) {
                    allDayStrip(layout, columnWidth: columnWidth)
                }
                hours(layout, columnWidth: columnWidth)
            }
            .onAppear { swipe.columns = columns }
            .onChange(of: columns) { _, new in swipe.columns = new }
        }
        .onHover { swipe.isHovering = $0 }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    /// The loaded events of `days`, once each — a multi-day event is
    /// listed under every day it covers.
    private func events(on days: [Date]) -> [CalendarEvent] {
        var seen = Set<String>()
        return days.flatMap { service.shownEvents(forDay: $0) }.filter { seen.insert($0.id).inserted }
    }

    // MARK: Navigation

    private func navigation(columns: WeekGridLayout.Columns, days: [Date]) -> some View {
        HStack(spacing: 2) {
            Button {
                service.goToToday()
            } label: {
                Text(title(of: days))
                    .font(Theme.bodyFont)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help(L10n.t(.weekGridBackToToday))
            Spacer(minLength: 0)
            HeaderIconButton(
                "chevron.left",
                help: L10n.t(columns == .week ? .weekGridPreviousWeek : .weekGridPreviousDay)
            ) { step(-1, columns: columns) }
            HeaderIconButton(
                "chevron.right",
                help: L10n.t(columns == .week ? .weekGridNextWeek : .weekGridNextDay)
            ) { step(1, columns: columns) }
        }
        .padding(.leading, 4)
    }

    private func step(_ steps: Int, columns: WeekGridLayout.Columns) {
        Self.step(service, by: steps, columns: columns)
    }

    /// Moves the selected day by `steps` times the column count.
    private static func step(_ service: CalendarService, by steps: Int, columns: WeekGridLayout.Columns) {
        let day = WeekGridLayout.step(from: service.selectedDay, by: steps, columns: columns, calendar: service.calendar)
        service.select(day: day)
    }

    /// "2 – 8 Mar" for a week, "Tue 3 Mar" for a day.
    private func title(of days: [Date]) -> String {
        guard let first = days.first, let last = days.last else { return "" }
        if days.count == 1 { return Self.dayFormatter.string(from: first) }
        return "\(Self.rangeFormatter.string(from: first)) – \(Self.rangeFormatter.string(from: last))"
    }

    // MARK: Heads and all-day strip

    /// Weekday and date per column; today's date in a filled circle.
    private func columnHeads(_ layout: WeekGridLayout, columnWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.labelWidth, height: 1)
            ForEach(layout.days) { day in
                let isToday = calendar.isDate(day.date, inSameDayAs: now)
                let isPast = day.date < calendar.startOfDay(for: now)
                VStack(spacing: 3) {
                    Text(Self.weekdayFormatter.string(from: day.date))
                        .font(Theme.captionFont)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .foregroundStyle(isToday ? Theme.accent : Theme.textTertiary)
                    Text("\(calendar.component(.day, from: day.date))")
                        .font(Theme.headlineFont)
                        .monospacedDigit()
                        .foregroundStyle(isToday ? Theme.inkOnAccent : isPast ? Theme.textTertiary : Theme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(isToday ? Theme.accent : .clear))
                }
                .frame(width: columnWidth)
            }
        }
    }

    /// All-day events above the hours, up to three per day.
    private func allDayStrip(_ layout: WeekGridLayout, columnWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Color.clear.frame(width: Self.labelWidth, height: 1)
            ForEach(layout.days) { day in
                VStack(spacing: 2) {
                    ForEach(day.allDay.prefix(3), id: \.id) { event in
                        Button {
                            service.open(event)
                        } label: {
                            Text(event.title)
                                .font(Theme.captionFont)
                                .fontWeight(.medium)
                                .lineLimit(1)
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 4)
                                .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(event.color.opacity(0.45))
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .help(event.title)
                    }
                    if day.allDay.count > 3 {
                        Text("+\(day.allDay.count - 3)")
                            .font(Theme.captionFont)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(.horizontal, Self.columnGap / 2)
                .frame(width: columnWidth, alignment: .top)
            }
        }
    }

    // MARK: Hours

    /// 24 hour rows under the labels, the day columns over them, opened at
    /// `layout.scrollHour` and again whenever the shown days change — or,
    /// away from today, when their events load and move the first one.
    /// Today's hour ticking over does not yank the grid.
    private func hours(_ layout: WeekGridLayout, columnWidth: CGFloat) -> some View {
        let showsToday = layout.days.contains { calendar.isDate($0.date, inSameDayAs: now) }
        let scrollKey = layout.days.map(\.date.timeIntervalSince1970) + [showsToday ? -1 : Double(layout.scrollHour)]
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    hourLabels
                    ForEach(layout.days) { day in
                        dayColumn(day, width: columnWidth)
                    }
                }
                .background(alignment: .topLeading) { hourLines }
                .padding(.top, 6)
            }
            .onAppear { proxy.scrollTo(layout.scrollHour, anchor: .top) }
            .onChange(of: scrollKey) { _, _ in proxy.scrollTo(layout.scrollHour, anchor: .top) }
        }
    }

    /// "08:00" (or "8 AM") at each hour line; each row is also the scroll
    /// target of its hour.
    private var hourLabels: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(hour == 0 ? "" : Self.hourLabel(hour))
                    .font(Theme.captionFont)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Theme.textQuaternary)
                    .frame(width: Self.labelWidth - 6, height: Self.hourHeight, alignment: .topTrailing)
                    .offset(y: -6)
                    .padding(.trailing, 6)
                    .id(hour)
            }
        }
    }

    private var hourLines: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.hairlineSoft).frame(height: 1)
                    Spacer(minLength: 0)
                }
                .frame(height: Self.hourHeight)
            }
        }
        .padding(.leading, Self.labelWidth)
    }

    /// One day: the tappable slot area, its blocks, and the now line when
    /// it is today.
    private func dayColumn(_ day: WeekGridLayout.Day, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            slotArea(day)
            ForEach(day.blocks) { block in
                blockView(block, in: day, columnWidth: width)
            }
            if calendar.isDate(day.date, inSameDayAs: now) {
                nowLine(on: day, width: width)
            }
        }
        .frame(width: width, height: Self.hourHeight * 24, alignment: .topLeading)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.hairlineSoft).frame(width: 1)
        }
    }

    /// Empty grid under the blocks. A tap reports the whole hour under the
    /// pointer through `onSlotTap`, when there is one.
    @ViewBuilder
    private func slotArea(_ day: WeekGridLayout.Day) -> some View {
        if let onSlotTap {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let hour = min(23, max(0, Int(location.y / Self.hourHeight)))
                    let start = calendar.date(byAdding: .hour, value: hour, to: day.date) ?? day.date
                    onSlotTap(start)
                }
        } else {
            Color.clear
        }
    }

    private func y(of date: Date, in day: WeekGridLayout.Day) -> CGFloat {
        CGFloat(date.timeIntervalSince(day.date) / 3600) * Self.hourHeight
    }

    private func blockView(_ block: WeekGridLayout.Block, in day: WeekGridLayout.Day, columnWidth: CGFloat) -> some View {
        let top = y(of: block.start, in: day)
        let height = max(y(of: block.shownEnd, in: day) - top, 14) - 1
        let slotWidth = (columnWidth - Self.columnGap * 2) / CGFloat(block.columnCount)
        let isPast = block.end <= now
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Button {
            service.open(block.event)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(block.event.title)
                    .font(Theme.captionFont)
                    .fontWeight(.semibold)
                    .lineLimit(height >= 34 ? 2 : 1)
                if height >= 30 {
                    Text(EventRow.time(block.event.start))
                        .font(Theme.captionFont)
                        .monospacedDigit()
                        .opacity(0.75)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Theme.textPrimary.opacity(isPast ? 0.6 : 1))
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(width: max(slotWidth - 1, 0), height: height, alignment: .topLeading)
            .background(shape.fill(block.event.color.opacity(isPast ? 0.25 : 0.45)))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(block.event.color.opacity(isPast ? 0.5 : 1))
                    .frame(width: 3)
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(PressableStyle())
        .help(block.event.title)
        .offset(x: Self.columnGap + slotWidth * CGFloat(block.column), y: top)
    }

    /// The red line across today at the current time.
    private func nowLine(on day: WeekGridLayout.Day, width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Circle().fill(Theme.critical).frame(width: 7, height: 7)
            Rectangle().fill(Theme.critical).frame(height: 1.5)
        }
        .frame(width: width + 3)
        .offset(x: -3, y: y(of: now, in: day) - 3.5)
        .allowsHitTesting(false)
    }

    // MARK: Clock and swipe

    /// The now line moves on the calendar refresh timer, once a minute;
    /// the swipe monitor lives while the grid is on screen.
    private func start() {
        now = Date()
        let clock = $now
        let timer = CalendarRefreshTimer(interval: .seconds(60)) { clock.wrappedValue = Date() }
        timer.start()
        nowTimer = timer
        let service = service
        swipe.install { steps, columns in
            Self.step(service, by: steps, columns: columns)
        }
    }

    private func stop() {
        nowTimer?.stop()
        nowTimer = nil
        swipe.remove()
    }

    // MARK: Formatters

    // In the system's locale, like the week strip of the other modes.
    private static let dayFormatter = DateFormatter(template: "EEE d MMM")
    private static let rangeFormatter = DateFormatter(template: "d MMM")
    private static let weekdayFormatter = DateFormatter(template: "EEE")

    /// "8 AM" where the locale reads a 12-hour clock, "08:00" elsewhere.
    private static let hourFormatter: DateFormatter = {
        let hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return hour.contains("a") ? DateFormatter(template: "j") : DateFormatter(format: "HH:mm")
    }()

    private static func hourLabel(_ hour: Int) -> String {
        // 1 January has no clock change, so every hour exists.
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour)) ?? Date()
        return hourFormatter.string(from: date)
    }
}

/// A horizontal two-finger trackpad swipe over the grid: one step per
/// gesture, once it has moved far enough sideways. Momentum is ignored.
@MainActor
final class WeekGridSwipe {
    var isHovering = false
    var columns: WeekGridLayout.Columns = .week

    private var monitor: Any?
    private var travel: CGSize = .zero
    private var fired = false
    private static let threshold: CGFloat = 50

    func install(onStep: @escaping @MainActor (Int, WeekGridLayout.Columns) -> Void) {
        remove()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, isHovering, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return event }
            if event.phase.contains(.began) {
                travel = .zero
                fired = false
            }
            travel.width += event.scrollingDeltaX
            travel.height += event.scrollingDeltaY
            let sideways = abs(travel.width) > abs(travel.height) * 1.5
            if !fired, sideways, abs(travel.width) >= Self.threshold {
                fired = true
                // Fingers moving right reveal what is to the left: earlier.
                onStep(travel.width > 0 ? -1 : 1, columns)
            }
            return sideways ? nil : event
        }
    }

    func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
