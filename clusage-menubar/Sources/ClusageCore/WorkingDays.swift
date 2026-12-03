/// WorkingDays.swift — optional "pace by working days" for monthly budgets.
///
/// The default pace treats every day of the month alike, so someone who is on PTO
/// for the last week looks "in reserve" for the whole month. With working days on,
/// the user marks the days they will not work (and any weekend days they will), and
/// the expected-usage line advances only through working days.
///
/// WHY a set of toggled dates and not a count: a count cannot say WHICH days are off.
/// A day off in the middle of the month changes how far along the month is today; the
/// same count at the end of the month does not. Dates work for past days off (sick),
/// future ones (PTO) and mid-month holidays, and any window length.
///
/// Days are local calendar dates (the days the user actually works). The budget itself
/// resets at 00:00 UTC on the 1st, so its window starts and ends part-way through a local
/// day: west of UTC it begins on the evening of the last local day of the previous month,
/// east of UTC it ends on the morning of the local 1st of the next month. The pace walks
/// every local day that overlaps the UTC window and clips each to it, so partial days at
/// both edges count as their share and no run-out lands after the reset. Those spill-over
/// days outside the local month use the weekday default (their toggles belong to another
/// month's grid).

import Foundation

/// The user's working-day choices, keyed by budget month.
public struct WorkingDaysSettings: Equatable, Sendable {
    public var enabled: Bool
    /// Month key ("2026-12") → days of the month whose state differs from the default.
    /// Default: weekdays work, weekend days do not (per the calendar's locale), so an
    /// empty set means "all weekdays".
    public var toggledByMonth: [String: Set<Int>]

    public init(enabled: Bool = false, toggledByMonth: [String: Set<Int>] = [:]) {
        self.enabled = enabled
        self.toggledByMonth = toggledByMonth
    }

    public static let disabled = WorkingDaysSettings()

    public static func monthKey(year: Int, month: Int) -> String {
        String(format: "%04d-%02d", year, month)
    }

    public func toggled(year: Int, month: Int) -> Set<Int> {
        toggledByMonth[Self.monthKey(year: year, month: month)] ?? []
    }

    /// The schedule for the budget month that ends at `resetsAt`, or nil when working days
    /// are off or the window is not a calendar month (a billing anniversary on the 15th has
    /// no month to lay the days over).
    public func schedule(budgetResetsAt resetsAt: Date?) -> WorkingSchedule? {
        guard enabled, let resetsAt, isMonthBoundaryReset(resetsAt),
              let periodDay = utcCalendar.date(byAdding: .day, value: -1, to: resetsAt)
        else { return nil }
        let c = utcCalendar.dateComponents([.year, .month], from: periodDay)
        guard let year = c.year, let month = c.month else { return nil }
        return WorkingSchedule(year: year, month: month, toggled: toggled(year: year, month: month))
    }

    /// The budget month (UTC) that contains `now`: what the settings grid shows.
    public static func budgetMonth(containing now: Date) -> (year: Int, month: Int) {
        let c = utcCalendar.dateComponents([.year, .month], from: now)
        return (c.year ?? 1970, c.month ?? 1)
    }

    /// Flip one day. Toggling back to the default removes the entry.
    public func toggling(day: Int, year: Int, month: Int) -> WorkingDaysSettings {
        var next = self
        let key = Self.monthKey(year: year, month: month)
        var set = next.toggledByMonth[key] ?? []
        if set.contains(day) { set.remove(day) } else { set.insert(day) }
        next.toggledByMonth[key] = set.isEmpty ? nil : set
        return next
    }

    /// Back to the default (all weekdays) for one month.
    public func resetting(year: Int, month: Int) -> WorkingDaysSettings {
        var next = self
        next.toggledByMonth[Self.monthKey(year: year, month: month)] = nil
        return next
    }

    /// Drops months before `year`/`month` minus one, so the stored dictionary does not
    /// grow forever. Keys are zero-padded, so string order is date order.
    public func pruned(keepingFromYear year: Int, month: Int) -> WorkingDaysSettings {
        let floor = month > 1 ? Self.monthKey(year: year, month: month - 1)
                              : Self.monthKey(year: year - 1, month: 12)
        var next = self
        next.toggledByMonth = toggledByMonth.filter { $0.key >= floor }
        return next
    }
}

/// One month's working days.
public struct WorkingSchedule: Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let toggled: Set<Int>

    public init(year: Int, month: Int, toggled: Set<Int> = []) {
        self.year = year
        self.month = month
        self.toggled = toggled
    }

    /// Gregorian in the caller's time zone and locale: the stored year/month are Gregorian
    /// numbers, so a non-Gregorian system calendar must not reinterpret them.
    private func gregorian(like calendar: Calendar) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        c.locale = calendar.locale
        c.firstWeekday = calendar.firstWeekday
        c.minimumDaysInFirstWeek = calendar.minimumDaysInFirstWeek
        return c
    }

    /// Local midnight starting `day` of this month (day may be daysInMonth + 1 for the end).
    private func startOfDay(_ day: Int, _ cal: Calendar) -> Date? {
        cal.date(from: DateComponents(year: year, month: month, day: day))
    }

    /// Local midnight of the 1st, for titling the month.
    public func monthStart(calendar: Calendar = .current) -> Date? {
        startOfDay(1, gregorian(like: calendar))
    }

    /// 0-based column of `day` in a week grid that starts on the calendar's first weekday.
    public func weekColumn(of day: Int, calendar: Calendar = .current) -> Int {
        let cal = gregorian(like: calendar)
        guard let start = startOfDay(day, cal) else { return 0 }
        return (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
    }

    public func daysInMonth(calendar: Calendar = .current) -> Int {
        let cal = gregorian(like: calendar)
        guard let first = startOfDay(1, cal) else { return 0 }
        return cal.range(of: .day, in: .month, for: first)?.count ?? 0
    }

    /// Whether `day` is a day the user works: the default for its weekday, flipped if toggled.
    public func isWorking(_ day: Int, calendar: Calendar = .current) -> Bool {
        let cal = gregorian(like: calendar)
        guard let start = startOfDay(day, cal) else { return false }
        let byDefault = !cal.isDateInWeekend(start)
        return toggled.contains(day) ? !byDefault : byDefault
    }

    public func workingDayCount(calendar: Calendar = .current) -> Int {
        let cal = gregorian(like: calendar)
        return (1...max(1, daysInMonth(calendar: cal))).filter { isWorking($0, calendar: cal) }.count
    }

    /// Working days as (start, end, length) in local time, each clipped to `window` when
    /// given. The budget window is UTC and the days are local, so at the month edges a
    /// local day is only partly inside it; `length` stays the full day so a partial day
    /// counts as its share of one. With a window, the local days just before the 1st and
    /// just after the last day are walked too: the UTC window can overlap either of them
    /// (day 0 and daysInMonth + 1 normalize to those dates; they are never toggled, so they
    /// keep the weekday default).
    private func workingIntervals(_ cal: Calendar, window: Range<Date>?) -> [(start: Date, end: Date, length: TimeInterval)] {
        var out: [(start: Date, end: Date, length: TimeInterval)] = []
        let last = max(1, daysInMonth(calendar: cal))
        let days = window == nil ? 1...last : 0...(last + 1)
        for day in days where isWorking(day, calendar: cal) {
            guard let start = startOfDay(day, cal), let end = startOfDay(day + 1, cal) else { continue }
            let from = max(start, window?.lowerBound ?? start)
            let to = min(end, window?.upperBound ?? end)
            if from < to { out.append((from, to, end.timeIntervalSince(start))) }
        }
        return out
    }

    /// Working days in `window` (whole days when nil), counting a clipped day as its share.
    public func workingDays(in window: Range<Date>?, calendar: Calendar = .current) -> Double {
        workingIntervals(gregorian(like: calendar), window: window)
            .reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / $1.length }
    }

    /// Working days elapsed at `now`: each finished working day counts 1 and the current
    /// working day counts the share of its length that has passed. Days are clipped to
    /// `window` when given.
    public func workingDaysElapsed(at now: Date, window: Range<Date>? = nil, calendar: Calendar = .current) -> Double {
        let cal = gregorian(like: calendar)
        return workingIntervals(cal, window: window).reduce(0) { sum, i in
            if now >= i.end { return sum + i.end.timeIntervalSince(i.start) / i.length }
            if now > i.start { return sum + now.timeIntervalSince(i.start) / i.length }
            return sum
        }
    }

    /// The instant after `days` more working days have passed since `now`, or nil when the
    /// window (or month) has fewer left. Walks forward day by day so days off are skipped,
    /// and never returns an instant at or after the end of `window`.
    public func date(afterWorkingDays days: Double, from now: Date, window: Range<Date>? = nil,
                     calendar: Calendar = .current) -> Date? {
        let cal = gregorian(like: calendar)
        var remaining = days
        for i in workingIntervals(cal, window: window) where now < i.end {
            let from = max(now, i.start)
            let available = i.end.timeIntervalSince(from) / i.length
            // `<=`: a burn that exactly fills the rest of this interval runs out at its end,
            // not at the start of the next working interval (or nil in the last one).
            if remaining <= available {
                return from.addingTimeInterval(remaining * i.length)
            }
            remaining -= available
        }
        return nil
    }
}

/// Pace for a monthly budget measured in working days instead of calendar time. Same
/// shape as `usagePace` so the meter and verdict code needs no second path. nil when the
/// reset is unknown or already past, or when the month has no working days.
public func workingDayPace(usedPercent: Double, schedule: WorkingSchedule, resetsAt: Date?,
                           now: Date, calendar: Calendar = .current) -> UsagePace? {
    guard let resetsAt, now < resetsAt else { return nil }
    // The budget window is the UTC month ending at the reset; local days are clipped to it
    // so a run-out can never land after the reset.
    // The end is capped at the UTC month boundary: ChatGPT reports the reset as 00:00:01, and
    // that stray second would otherwise count as a sliver of the next local day (making a
    // month with every day off still have "working days").
    var utcMonth = DateComponents(); utcMonth.year = schedule.year; utcMonth.month = schedule.month; utcMonth.day = 1
    let window: Range<Date>? = utcCalendar.date(from: utcMonth).flatMap { start in
        let end = min(resetsAt, utcCalendar.date(byAdding: .month, value: 1, to: start) ?? resetsAt)
        return start < end ? start..<end : nil
    }
    let total = schedule.workingDays(in: window, calendar: calendar)
    guard total > 0 else { return nil }

    let elapsed = min(total, schedule.workingDaysElapsed(at: now, window: window, calendar: calendar))
    let fraction = elapsed / total
    let used = max(0, min(100, usedPercent))

    var projected: Double?
    var runsOut: Date?
    if elapsed > 0, fraction >= paceMinimumElapsedFraction {
        projected = used / fraction
        if used > 0, used < 100, used / fraction > 100 {
            let workingDaysLeft = (100 - used) / (used / elapsed)
            runsOut = schedule.date(afterWorkingDays: workingDaysLeft, from: now, window: window, calendar: calendar)
        }
    }
    return UsagePace(elapsedFraction: fraction, expectedPercent: fraction * 100,
                     projectedPercent: projected, runsOutAt: runsOut)
}
