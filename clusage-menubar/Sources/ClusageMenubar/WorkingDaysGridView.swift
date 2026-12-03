/// WorkingDaysGridView.swift — a month grid for marking working days, hosted as a menu item.
///
/// The on/off switch is the first row of the same view, so turning pace on never closes the
/// menu (a standard menu item would): the grid is always shown, dimmed and inert until the
/// switch is on. Click a day to flip it: weekdays start as working days and weekend days as days off, and
/// any day can be flipped (PTO, holidays, sick days, a weekend push). Plain AppKit drawing
/// like MenuCardView. The model and its rules are ClusageCore.WorkingDaysSettings.

import AppKit
import ClusageCore

final class WorkingDaysGridView: NSView {

    private static let cell: CGFloat = 32
    private static let pad: CGFloat = 14
    private static let toggleH: CGFloat = 30
    private static let titleH: CGFloat = 26
    private static let weekdayH: CGFloat = 16
    private static let footerH: CGFloat = 26
    static let width: CGFloat = cell * 7 + pad * 2

    private let year: Int
    private let month: Int
    private let calendar: Calendar
    private let todayDay: Int?
    private var settings: WorkingDaysSettings
    private let onChange: (WorkingDaysSettings) -> Void
    private let monthTitle: String
    private let rows: Int
    private let daysInMonth: Int
    private var resetRect: NSRect = .zero
    private var toggleRect: NSRect = .zero

    init(settings: WorkingDaysSettings, now: Date, calendar: Calendar = .current,
         onChange: @escaping (WorkingDaysSettings) -> Void) {
        let m = WorkingDaysSettings.budgetMonth(containing: now)
        self.year = m.year
        self.month = m.month
        self.calendar = calendar
        self.settings = settings
        self.onChange = onChange

        let schedule = WorkingSchedule(year: m.year, month: m.month)
        daysInMonth = schedule.daysInMonth(calendar: calendar)
        let lead = schedule.weekColumn(of: 1, calendar: calendar)
        rows = (lead + daysInMonth + 6) / 7

        // The budget month is a Gregorian year/month, so the title and "today" must be read
        // in Gregorian too; a Japanese/Buddhist/Hebrew system calendar would otherwise show a
        // different year and never match the grid.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        gregorian.locale = calendar.locale

        let fmt = DateFormatter()
        fmt.calendar = gregorian
        fmt.locale = calendar.locale ?? .autoupdatingCurrent
        fmt.timeZone = calendar.timeZone
        fmt.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        monthTitle = schedule.monthStart(calendar: calendar).map { fmt.string(from: $0) } ?? ""

        // "Today" only when the local date falls in the budget month shown.
        let local = gregorian.dateComponents([.year, .month, .day], from: now)
        todayDay = (local.year == m.year && local.month == m.month) ? local.day : nil

        let height = Self.toggleH + Self.titleH + Self.weekdayH + CGFloat(rows) * Self.cell + Self.footerH
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: height))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var schedule: WorkingSchedule {
        WorkingSchedule(year: year, month: month, toggled: settings.toggled(year: year, month: month))
    }

    private func cellRect(day: Int) -> NSRect {
        let index = schedule.weekColumn(of: 1, calendar: calendar) + day - 1
        return NSRect(x: Self.pad + CGFloat(index % 7) * Self.cell,
                      y: Self.toggleH + Self.titleH + Self.weekdayH + CGFloat(index / 7) * Self.cell,
                      width: Self.cell, height: Self.cell)
    }

    override func draw(_ dirtyRect: NSRect) {
        let sched = schedule
        let working = sched.workingDayCount(calendar: calendar)
        let on = settings.enabled
        drawSwitch(on: on)

        // Everything below the switch is dimmed while pace by working days is off.
        let dim: CGFloat = on ? 1 : 0.4
        NSGraphicsContext.current?.cgContext.setAlpha(dim)
        let top = Self.toggleH
        let title = "\(monthTitle) · \(working) working day\(working == 1 ? "" : "s")"
        title.draw(at: NSPoint(x: Self.pad, y: top + 6), withAttributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])

        // Weekday initials, starting on the calendar's first weekday.
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let small: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor]
        for col in 0..<7 {
            let symbol = symbols[(calendar.firstWeekday - 1 + col) % 7]
            let size = symbol.size(withAttributes: small)
            symbol.draw(at: NSPoint(x: Self.pad + CGFloat(col) * Self.cell + (Self.cell - size.width) / 2,
                                    y: top + Self.titleH + 1), withAttributes: small)
        }

        for day in 1...max(1, daysInMonth) {
            let rect = cellRect(day: day).insetBy(dx: 2, dy: 2)
            let isWorking = sched.isWorking(day, calendar: calendar)
            // Whether the day works before any toggle: a toggled working day was off by default.
            let defaultWorking = isWorking != sched.toggled.contains(day)
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            var textColor = NSColor.labelColor
            if isWorking {
                CardPalette.accent.setFill()
                path.fill()
                textColor = .white
            } else if defaultWorking {
                // A weekday marked off: outlined so it reads as a choice, not a weekend.
                NSColor.secondaryLabelColor.setStroke()
                path.lineWidth = 1
                path.stroke()
                textColor = .secondaryLabelColor
            } else {
                textColor = .tertiaryLabelColor
            }
            let font = day == todayDay ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold)
                                       : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            let label = "\(day)"
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let size = label.size(withAttributes: attrs)
            label.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
            if day == todayDay {
                // Today: a dot under the number, visible on filled and empty cells alike.
                textColor.setFill()
                NSBezierPath(ovalIn: NSRect(x: rect.midX - 1.5, y: rect.maxY - 6, width: 3, height: 3)).fill()
            }
        }

        let footerY = Self.toggleH + Self.titleH + Self.weekdayH + CGFloat(rows) * Self.cell + 6
        "Click a day to toggle".draw(at: NSPoint(x: Self.pad, y: footerY), withAttributes: small)
        let isDefault = settings.toggled(year: year, month: month).isEmpty
        let resetAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: isDefault ? NSColor.tertiaryLabelColor : CardPalette.accent]
        let reset = "Reset to weekdays"
        let size = reset.size(withAttributes: resetAttrs)
        let origin = NSPoint(x: Self.width - Self.pad - size.width, y: footerY)
        reset.draw(at: origin, withAttributes: resetAttrs)
        resetRect = NSRect(origin: origin, size: size).insetBy(dx: -4, dy: -4)
    }

    /// A checkbox and its label, drawn here rather than as an NSButton so one view owns every click.
    private func drawSwitch(on: Bool) {
        let box = NSRect(x: Self.pad, y: 8, width: 14, height: 14)
        let path = NSBezierPath(roundedRect: box, xRadius: 3.5, yRadius: 3.5)
        if on {
            CardPalette.accent.setFill()
            path.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + 3.5, y: box.midY))
            tick.line(to: NSPoint(x: box.minX + 6, y: box.maxY - 3.5))
            tick.line(to: NSPoint(x: box.maxX - 3, y: box.minY + 3.5))
            tick.lineWidth = 1.8
            tick.lineCapStyle = .round
            tick.lineJoinStyle = .round
            NSColor.white.setStroke()
            tick.stroke()
        } else {
            NSColor.secondaryLabelColor.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
        let label = "Pace by Working Days"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        let size = label.size(withAttributes: attrs)
        label.draw(at: NSPoint(x: box.maxX + 8, y: 15 - size.height / 2), withAttributes: attrs)
        toggleRect = NSRect(x: 0, y: 0, width: Self.width, height: Self.toggleH)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if toggleRect.contains(point) {
            settings.enabled.toggle()
        } else if !settings.enabled {
            return   // the grid is inert until the switch is on
        } else if resetRect.contains(point) {
            settings = settings.resetting(year: year, month: month)
        } else if let day = (1...max(1, daysInMonth)).first(where: { cellRect(day: $0).contains(point) }) {
            settings = settings.toggling(day: day, year: year, month: month)
        } else {
            return
        }
        onChange(settings)
        needsDisplay = true
    }
}
