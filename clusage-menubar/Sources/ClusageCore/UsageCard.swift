/// UsageCard.swift — what the dropdown shows, as plain data.
///
/// The dropdown follows the layout dedicated trackers have converged on, with
/// CodexBar as the reference and Claude Usage Tracker / ClaudeBar close behind:
/// a provider header with plan badge and freshness line; one meter per limit
/// with a marker where an even burn would be, the reset countdown plus clock
/// time, and a pace verdict ("On pace" / "14% in reserve" / "Runs out in 2h");
/// then, where local logs make it possible, cost tiles, a daily cost chart and
/// the top models.
///
/// WHY a model in ClusageCore rather than building NSViews directly: every
/// sentence here has edge cases (unknown resets, a limit hit mid-window, a
/// budget that is not a limit) that the test runner can pin without AppKit.
/// MenuCardView only turns these values into pixels.

import Foundation

// MARK: - Model

/// Colour role for a meter or status line. Maps onto the Claude gauge bands.
public enum UsageSeverity: Equatable, Sendable {
    case normal, warning, critical

    public init(_ band: Band) {
        switch band {
        case .ok:       self = .normal
        case .warn:     self = .warning
        case .critical: self = .critical
        }
    }
}

public struct UsageStatusText: Equatable, Sendable {
    public let text: String
    public let severity: UsageSeverity

    public init(_ text: String, _ severity: UsageSeverity) {
        self.text = text
        self.severity = severity
    }
}

/// Hover text for a meter's pace marker: where an even spread would be, then the
/// meter's own pace verdict restated against the line. Reusing `status` keeps the
/// tooltip from ever disagreeing with the text under the bar.
public func paceTooltip(pacePercent: Double, status: UsageStatusText?) -> String {
    let head = "At an even pace you'd be at \(Int(pacePercent.rounded()))% by now."
    guard let text = status?.text else { return head }
    if text == "On pace" { return head + " You're right on it." }
    if text.hasSuffix("in reserve") { return head + " You're under that, with \(text)." }
    if text.hasSuffix("in deficit") { return head + " You're past that, with \(text)." }
    if text.hasPrefix("Runs out") { return head + " You're past that. \(text)." }
    return head + " \(text)."   // "Limit reached"
}

/// One limit: title line, bar with pace marker, reset line with pace verdict.
public struct UsageMeter: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    /// "10% used" — the view emphasises the first word.
    public let valueText: String
    /// 0–100 fill; nil draws an empty track ("no data").
    public let fillPercent: Int?
    public let severity: UsageSeverity
    /// Where an even burn would be by now, 0–100; nil hides the marker.
    public let paceMarkerPercent: Double?
    public let detail: String
    public let status: UsageStatusText?

    public init(title: String, subtitle: String?, valueText: String, fillPercent: Int?,
                severity: UsageSeverity, paceMarkerPercent: Double?, detail: String,
                status: UsageStatusText?) {
        self.title = title
        self.subtitle = subtitle
        self.valueText = valueText
        self.fillPercent = fillPercent
        self.severity = severity
        self.paceMarkerPercent = paceMarkerPercent
        self.detail = detail
        self.status = status
    }
}

/// A stat tile: sentence-case label, headline value, small detail.
public struct UsageStat: Equatable, Sendable {
    public let label: String
    public let value: String
    public let detail: String?

    public init(label: String, value: String, detail: String?) {
        self.label = label
        self.value = value
        self.detail = detail
    }
}

/// Daily columns, oldest first with today last (drawn as the emphasis bar).
public struct UsageDailyChart: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let trailing: String?
    public let values: [Double]
    /// One hover line per column.
    public let tooltips: [String]
    public let startLabel: String
    public let endLabel: String
    /// The one direct label on the plot: the tallest column's value.
    public let peakIndex: Int?
    public let peakLabel: String?

    public init(title: String, subtitle: String?, trailing: String?, values: [Double],
                tooltips: [String], startLabel: String, endLabel: String,
                peakIndex: Int?, peakLabel: String?) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
        self.values = values
        self.tooltips = tooltips
        self.startLabel = startLabel
        self.endLabel = endLabel
        self.peakIndex = peakIndex
        self.peakLabel = peakLabel
    }
}

public struct UsageBreakdownRow: Equatable, Sendable {
    public let name: String
    /// 0...1 bar length relative to the largest row.
    public let fraction: Double
    public let value: String

    public init(name: String, fraction: Double, value: String) {
        self.name = name
        self.fraction = fraction
        self.value = value
    }
}

public struct UsageBreakdown: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    public let rows: [UsageBreakdownRow]

    public init(title: String, subtitle: String?, rows: [UsageBreakdownRow]) {
        self.title = title
        self.subtitle = subtitle
        self.rows = rows
    }
}

public struct UsageCallout: Equatable, Sendable {
    public let text: String
    public let detail: String?
    public let severity: UsageSeverity
    /// Right-aligned beside `text` ("since 2h ago").
    public let age: String?

    public init(text: String, detail: String?, severity: UsageSeverity, age: String? = nil) {
        self.text = text
        self.detail = detail
        self.severity = severity
        self.age = age
    }
}

public enum UsageCardBlock: Equatable, Sendable {
    case meter(UsageMeter)
    case stats([UsageStat])
    case dailyChart(UsageDailyChart)
    case breakdown(UsageBreakdown)
    case callout(UsageCallout)
    case note(String)
    /// Toggle row for the card's stats area (cost tiles, daily chart, top models).
    /// One per card, so a single click hides or shows all of them.
    case sectionHeader(section: String, title: String, collapsed: Bool)
}

/// Stable id of the collapsible stats area (the usage meters, notes and callouts
/// never collapse). Persisted via `sectionCollapseKey`, so renaming it resets
/// the user's choice.
public enum CardSection {
    public static let stats = "stats"
    public static let all = [stats]
}

extension UsageCardBlock {
    /// The collapsible section a toggle row controls; nil for every other block.
    public var sectionID: String? {
        if case .sectionHeader(let id, _, _) = self { return id }
        return nil
    }
}

/// UserDefaults key for one provider's section state. Pure so the format is pinned by tests.
public func sectionCollapseKey(provider: Provider, section: String) -> String {
    "section_collapsed.\(provider.rawValue).\(section)"
}

public struct UsageCard: Equatable, Sendable {
    /// nil for a card that belongs to no provider (the Issues section): no glyph.
    public let provider: Provider?
    public let title: String
    /// Plan name ("Business"), when a provider reports one.
    public let badge: String?
    /// "Updated 2m ago"; nil before the first result.
    public let freshness: String?
    public let blocks: [UsageCardBlock]

    public init(provider: Provider?, title: String, badge: String?, freshness: String?,
                blocks: [UsageCardBlock]) {
        self.provider = provider
        self.title = title
        self.badge = badge
        self.freshness = freshness
        self.blocks = blocks
    }
}

// MARK: - Text helpers

/// "4h 6m", "6d 8h", "38m": menuBarCountdown with the spaces the dropdown can
/// afford. "<1m" when imminent, "–" when unknown.
public func detailCountdown(to date: Date?, from now: Date = Date()) -> String {
    menuBarCountdown(to: date, from: now)
        .replacingOccurrences(of: #"([dh])(\d)"#, with: "$1 $2", options: .regularExpression)
}

/// A future moment, only as specific as it needs to be: "1:30 PM" later today,
/// "Mon 2:00 PM" within six days, "Oct 12" beyond.
///
/// WHY six days, not seven: a weekly reset one week out lands on today's
/// weekday, and "Thu 1:30 PM" on a Thursday reads as today.
public func resetClockText(_ date: Date, now: Date, calendar: Calendar = .current,
                           locale: Locale = .autoupdatingCurrent) -> String {
    if calendar.isDate(date, inSameDayAs: now) {
        return menuBarTime(date, locale: locale, timeZone: calendar.timeZone)
    }
    if date.timeIntervalSince(now) < 6 * 24 * 3600 {
        return menuDetailTime(date, locale: locale, timeZone: calendar.timeZone)
    }
    return shortDayText(date, calendar: calendar, locale: locale)
}

/// "Resets in 4h 6m · 1:30 PM" — countdown first (it answers "how long?"),
/// clock time second (it answers "is that before my meeting?").
public func resetSentence(_ resetsAt: Date?, now: Date, calendar: Calendar = .current,
                          locale: Locale = .autoupdatingCurrent) -> String {
    guard let resetsAt else { return "Reset time not reported" }
    guard resetsAt.timeIntervalSince(now) >= 60 else { return "Resetting now" }
    return "Resets in \(detailCountdown(to: resetsAt, from: now)) · "
        + resetClockText(resetsAt, now: now, calendar: calendar, locale: locale)
}

/// "just now", "4m ago", "3h ago", "2d ago".
public func relativeAgo(_ date: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    guard seconds >= 60 else { return "just now" }
    let minutes = Int(seconds / 60)
    if minutes < 60 { return "\(minutes)m ago" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours)h ago" }
    return "\(hours / 24)d ago"
}

/// What the pace math concluded, before wording: the dropdown sentence (`paceStatus`) and
/// the menu bar's short form (`menuBarWeeklyPace`) must never disagree.
public enum PaceVerdict: Equatable, Sendable {
    case limitReached
    case onPace
    case reserve(points: Int)
    case runsOut(at: Date)
    case deficit(points: Int)
}

/// nil when there is no verdict yet: unknown reset, or too little of the window elapsed.
public func paceVerdict(pace: UsagePace?, usedPercent: Double, limitReached: Bool) -> PaceVerdict? {
    if limitReached { return .limitReached }
    guard let pace, pace.projectedPercent != nil else { return nil }
    let gap = usedPercent - pace.expectedPercent
    if abs(gap) <= paceOnPaceTolerance { return .onPace }
    if gap < 0 { return .reserve(points: Int((-gap).rounded())) }
    if let out = pace.runsOutAt { return .runsOut(at: out) }
    return .deficit(points: Int(gap.rounded()))
}

/// The pace verdict beside a meter's reset line.
///
/// Deficit is reported as its consequence ("Runs out in 2h 10m") rather than
/// "11% in deficit": the two always coincide (above the even line means the
/// average rate empties the limit before the reset), and the run-out time is
/// the half you can act on. The deficit itself is visible on the bar.
public func paceStatus(pace: UsagePace?, usedPercent: Double, limitReached: Bool,
                       now: Date) -> UsageStatusText? {
    switch paceVerdict(pace: pace, usedPercent: usedPercent, limitReached: limitReached) {
    case nil:                   return nil
    case .limitReached:         return UsageStatusText("Limit reached", .critical)
    case .onPace:               return UsageStatusText("On pace", .normal)
    case .reserve(let n):       return UsageStatusText("\(n)% in reserve", .normal)
    case .runsOut(let out):     return UsageStatusText("Runs out in \(detailCountdown(to: out, from: now))", .warning)
    case .deficit(let n):       return UsageStatusText("\(n)% in deficit", .warning)
    }
}

/// The weekly pace verdict at menu bar length. "–" when there is none: no bucket, unknown
/// reset, or under paceMinimumElapsedFraction of the week elapsed.
public func menuBarWeeklyPace(_ bucket: Bucket?, now: Date) -> UsageStatusText {
    guard let b = bucket else { return UsageStatusText("–", .normal) }
    let pace = usagePace(usedPercent: Double(b.percent), resetsAt: b.resetsAt,
                         windowLength: UsageWindow.week, now: now)
    switch paceVerdict(pace: pace, usedPercent: Double(b.percent), limitReached: b.percent >= 100) {
    case nil:               return UsageStatusText("–", .normal)
    case .limitReached:     return UsageStatusText("limit hit", .critical)
    case .onPace:           return UsageStatusText("on pace", .normal)
    case .reserve(let n):   return UsageStatusText("\(n)% reserve", .normal)
    case .runsOut(let out): return UsageStatusText("out in \(menuBarCountdown(to: out, from: now))", .warning)
    case .deficit(let n):   return UsageStatusText("\(n)% over pace", .warning)
    }
}

/// Degraded-fetch reasons (UsageFetcher's vocabulary) as a headline + how to fix it.
/// The cookie reasons only surface when Claude Code is not installed (see
/// `resolveClaudeUsage`), so an expired cookie can suggest installing it.
public func claudeFailureText(_ reason: String) -> (title: String, detail: String) {
    switch reason {
    case "cli_missing":
        return ("Claude Code not installed",
                "Install the Claude Code CLI, or paste a cookie in Settings → Set Session Cookie…")
    case "cli_signed_out":
        return ("Claude Code not signed in", "Sign in to Claude Code in the terminal, then choose Refresh Now.")
    case "cli_no_usage":
        return ("Claude Code reported no usage",
                "Run “claude update” in the terminal. If that doesn’t help, paste a cookie in Settings → Set Session Cookie…")
    case "cli_unavailable":
        return ("Couldn’t get Claude usage",
                "Clusage will try again at the next refresh. To check now, choose Open Claude Usage below.")
    case "cli_failed":
        return ("Claude Code didn’t respond",
                "If this continues, run “claude update”, then “claude -p /usage” in the terminal to see the error.")
    case "no_org_id":
        return ("Session cookie is incomplete",
                "Copy the whole Cookie value again, then paste it in Settings → Set Session Cookie…")
    case "http_401":
        return ("Session cookie expired",
                "Paste a new one in Settings → Set Session Cookie…, or install the Claude Code CLI to stop needing one.")
    case "network":
        return ("Can’t reach claude.ai",
                "Check your internet connection. Clusage will try again at the next refresh.")
    case "http_5xx":
        return ("claude.ai returned an error", "Nothing to fix here. Clusage will try again at the next refresh.")
    default:
        return ("Unrecognized usage data", "Its format may have changed. Choose Check for Updates… below.")
    }
}

private func freshnessText(_ updatedAt: Date?, now: Date) -> String? {
    updatedAt.map { "Updated \(relativeAgo($0, now: now))" }
}

private func shortDayText(_ date: Date, calendar: Calendar, locale: Locale) -> String {
    let fmt = DateFormatter()
    fmt.locale = locale
    fmt.timeZone = calendar.timeZone
    fmt.setLocalizedDateFormatFromTemplate("MMMd")
    return fmt.string(from: date)
}

/// A limit bucket as a meter; a missing bucket stays visible as an empty track
/// so the layout doesn't jump when the API omits one for a refresh.
private func limitMeter(title: String, subtitle: String?, bucket: Bucket?,
                        windowLength: TimeInterval, now: Date,
                        calendar: Calendar, locale: Locale) -> UsageMeter {
    guard let b = bucket else {
        return UsageMeter(title: title, subtitle: subtitle, valueText: "–", fillPercent: nil,
                          severity: .normal, paceMarkerPercent: nil,
                          detail: "Not reported", status: nil)
    }
    let pace = usagePace(usedPercent: Double(b.percent), resetsAt: b.resetsAt,
                         windowLength: windowLength, now: now)
    return UsageMeter(
        title: title, subtitle: subtitle, valueText: "\(b.percent)% used",
        fillPercent: b.percent, severity: UsageSeverity(band(forPercent: b.percent)),
        paceMarkerPercent: pace?.expectedPercent,
        detail: resetSentence(b.resetsAt, now: now, calendar: calendar, locale: locale),
        status: paceStatus(pace: pace, usedPercent: Double(b.percent),
                           limitReached: b.percent >= 100, now: now))
}

/// claude.ai's "This week's usage by product", minus the products at 0%. nil when nothing
/// was used yet: rows of 0% say nothing.
private func weekByProductBreakdown(_ shares: [WeekShare]) -> UsageBreakdown? {
    let rows = shares.filter { $0.percent > 0 }.map {
        UsageBreakdownRow(name: $0.name, fraction: Double($0.percent) / 100, value: "\($0.percent)%")
    }
    guard !rows.isEmpty else { return nil }
    return UsageBreakdown(title: "This week by product", subtitle: "share of usage", rows: rows)
}

/// Monthly spend against the org budget, paced like the Codex monthly limit: where an even
/// burn through the UTC month would be, and when the current rate runs out. The reset follows
/// `Spend.nextReset`.
private func spendMeter(_ spend: Spend, now: Date, calendar: Calendar, locale: Locale,
                        workingDays: WorkingDaysSettings) -> UsageMeter {
    func money(_ minor: Int) -> String { spend.formatted(minor, locale: locale) }
    let remaining = max(0, spend.limitMinor - spend.usedMinor)
    // Exact ratio, not the rounded percent: 99.6% of the budget gone is a different verdict from 100%.
    // Guarded like Spend.percent: Spend.init is public and accepts a zero limit.
    let exact = spend.limitMinor > 0 ? Double(spend.usedMinor) / Double(spend.limitMinor) * 100 : 0
    let reached = spend.usedMinor >= spend.limitMinor
    let resetsAt = spend.nextReset(after: now)
    let pace = monthlyPace(usedPercent: exact, resetsAt: resetsAt, now: now,
                           periodCalendar: spend.periodCalendar, localCalendar: calendar, workingDays: workingDays)
    return UsageMeter(
        title: "Monthly spend", subtitle: "\(money(remaining)) remaining",
        valueText: "\(money(spend.usedMinor)) of \(money(spend.limitMinor))",
        fillPercent: spend.percent, severity: UsageSeverity(band(forPercent: spend.percent)),
        paceMarkerPercent: pace?.expectedPercent,
        detail: resetSentence(resetsAt, now: now, calendar: calendar, locale: locale),
        status: paceStatus(pace: pace, usedPercent: exact, limitReached: reached, now: now))
}

/// Pace for a calendar-month budget: by working days when the user turned that on and the window
/// is a calendar month, otherwise by elapsed calendar time. `periodCalendar` measures the window
/// (a UTC month for Claude); `localCalendar` is where the user's working days fall.
private func monthlyPace(usedPercent: Double, resetsAt: Date?, now: Date, periodCalendar: Calendar,
                         localCalendar: Calendar, workingDays: WorkingDaysSettings) -> UsagePace? {
    if let schedule = workingDays.schedule(budgetResetsAt: resetsAt) {
        return workingDayPace(usedPercent: usedPercent, schedule: schedule, resetsAt: resetsAt,
                              now: now, calendar: localCalendar)
    }
    return monthlyUsagePace(usedPercent: usedPercent, resetsAt: resetsAt, now: now, calendar: periodCalendar)
}

// MARK: - Claude card

/// The Claude card. `failureReason` wins over `snapshot` (the fetcher never
/// reports both); both nil means the first fetch hasn't landed yet.
///
/// The cost extras come from the local Claude Code logs, so they are independent of
/// the usage fetch and also show for usage-based orgs, under the spend meter.
/// `extrasEnabled` is false on a Mac with no Claude projects folder (no extras, no
/// "waiting" note); `scanFailed` / `summary` / `pricing` mean what they do on the
/// Codex card.
public func claudeUsageCard(snapshot: UsageSnapshot?, failureReason: String?, updatedAt: Date?,
                            now: Date, calendar: Calendar = .current,
                            locale: Locale = .autoupdatingCurrent,
                            workingDays: WorkingDaysSettings = .disabled,
                            extrasEnabled: Bool = false, summary: ClaudeSummary? = nil,
                            scanFailed: Bool = false,
                            pricing: PricingStatus = .ready,
                            collapsed: Set<String> = []) -> UsageCard {
    var blocks: [UsageCardBlock] = []
    if failureReason != nil {
        // The cause and next step live in the Issues section (reported by the
        // fetch lane, after a repeat for transient errors); the card only says
        // there is nothing to show.
        blocks.append(.note("Usage unavailable"))
    } else if let spend = snapshot?.spendOnly {
        // Usage-based org: no plan windows exist, so empty Session/Weekly tracks
        // would read as missing data. Show only the monthly budget.
        blocks.append(.meter(spendMeter(spend, now: now, calendar: calendar, locale: locale,
                                         workingDays: workingDays)))
    } else if let snap = snapshot {
        // A plan with no 5-hour limit (2026-12 $200/mo plan) would show a permanently empty
        // Session track; drop it so the card is about the week.
        if !snap.isWeeklyOnly {
            blocks.append(.meter(limitMeter(title: "Session", subtitle: "5-hour", bucket: snap.session,
                                            windowLength: UsageWindow.fiveHours, now: now,
                                            calendar: calendar, locale: locale)))
        }
        blocks.append(.meter(limitMeter(title: "Weekly", subtitle: "all models", bucket: snap.weeklyAll,
                                        windowLength: UsageWindow.week, now: now,
                                        calendar: calendar, locale: locale)))
        if let scoped = snap.weeklyScoped {
            blocks.append(.meter(limitMeter(title: "Weekly", subtitle: "\(scoped.label.capitalized) only",
                                            bucket: scoped, windowLength: UsageWindow.week, now: now,
                                            calendar: calendar, locale: locale)))
        }
        if let breakdown = weekByProductBreakdown(snap.weekByProduct) {
            blocks.append(.breakdown(breakdown))
        }
    } else {
        blocks.append(.note("Waiting for first fetch…"))
    }
    if extrasEnabled {
        if scanFailed {
            blocks.append(.callout(UsageCallout(text: "Cost estimates unavailable",
                                                detail: "The Claude log scan failed", severity: .warning)))
        } else if let summary {
            blocks += costBlocks(summary, source: "Claude Code", pricing: pricing, now: now,
                                 calendar: calendar, locale: locale, collapsed: collapsed)
        } else {
            blocks.append(.note("Waiting for first scan…"))
        }
    }
    return UsageCard(provider: .claude, title: "Claude", badge: nil,
                     freshness: freshnessText(updatedAt, now: now), blocks: blocks)
}

// MARK: - Codex card

/// The Codex card, assembled from the three Codex lanes: the session-log scan
/// (`summary` / `scanFailed`), the ChatGPT usage fetch (`plan` / `accountLimits`) and the
/// personal `budget` used when no limit exists.
///
/// `accountLimits` replaces the limits in the session logs, which are only as fresh as the
/// last Codex turn on this Mac. A failed fetch passes a nil `plan`: the credits meter is left
/// out, and without rate-limit windows the budget meter goes in (when prices are available;
/// the budget is in dollars, so without a price book there is no meter). The cause is
/// reported through IssueCenter (see `codexLimitFailureText`).
///
/// `pricing` says why dollar figures are missing when `summary` was aggregated
/// without a price book: still loading, or the fetch failed with no cache.
/// Token counts always show; a dollar figure is never invented.
public func codexUsageCard(summary: CodexSummary?, scanFailed: Bool,
                           plan: CodexPlanUsage?, accountLimits: CodexLimitStatus? = nil,
                           budget: Double, updatedAt: Date?, now: Date,
                           calendar: Calendar = .current,
                           locale: Locale = .autoupdatingCurrent,
                           workingDays: WorkingDaysSettings = .disabled,
                           pricing: PricingStatus = .ready,
                           collapsed: Set<String> = []) -> UsageCard {
    var blocks: [UsageCardBlock] = []
    let limits = accountLimits ?? summary?.limitStatus
    let hasWindows = limits?.primaryUsedPercent != nil || limits?.secondaryUsedPercent != nil

    // Limits first: they are what the menu bar raised the question about.
    if let session = limits?.sessionBucket {
        blocks.append(.meter(limitMeter(
            title: "Session", subtitle: "5-hour", bucket: session,
            windowLength: UsageWindow.fiveHours, now: now, calendar: calendar, locale: locale)))
    }
    if let week = limits?.weeklyBucket {
        blocks.append(.meter(limitMeter(
            title: "Weekly", subtitle: nil, bucket: week,
            windowLength: UsageWindow.week, now: now, calendar: calendar, locale: locale)))
    }
    if let plan {
        blocks.append(.meter(spendControlMeter(plan, now: now, calendar: calendar, locale: locale,
                                               workingDays: workingDays)))
    } else if let summary, !hasWindows, summary.pricesAvailable {
        // The budget is in dollars; without prices there is nothing to measure it with.
        blocks.append(.meter(budgetMeter(summary: summary, budget: budget, now: now,
                                         calendar: calendar, locale: locale)))
    }

    // Log-reported flags, unless the credits meter already says the same thing.
    if let limits, limits.isLimited, plan?.reached != true {
        var reason = "Usage limited"
        if limits.spendControlReached == true { reason = "Org spend control reached" }
        else if let kind = limits.rateLimitReachedType { reason = codexReachedText(kind) }
        else if limits.hasCredits == false { reason = "Out of credits" }
        let source = accountLimits != nil ? "Reported by ChatGPT" : "Reported by the latest Codex session"
        blocks.append(.callout(UsageCallout(text: reason, detail: source, severity: .critical)))
    } else if let balance = limits?.creditBalance {
        blocks.append(.note("Credits remaining: \(formatCost(balance))"))
    }

    if scanFailed {
        blocks.append(.callout(UsageCallout(text: "Codex usage unavailable",
                                            detail: "The session-log scan failed", severity: .warning)))
    } else if let summary {
        blocks += costBlocks(summary, source: "Codex", pricing: pricing, now: now,
                             calendar: calendar, locale: locale, collapsed: collapsed)
    } else {
        blocks.append(.note("Waiting for first scan…"))
    }

    let badge = (plan?.planType ?? limits?.planType).map { $0.capitalized }
    return UsageCard(provider: .codex, title: "Codex", badge: badge,
                     freshness: freshnessText(updatedAt, now: now), blocks: blocks)
}

/// Callout text for a `rate_limit_reached_type` kind; the raw identifier means nothing to a user.
private func codexReachedText(_ kind: String) -> String {
    switch kind {
    case "workspace_owner_credits_depleted", "workspace_member_credits_depleted":
        return "Workspace out of credits"
    case "workspace_owner_usage_limit_reached", "workspace_member_usage_limit_reached":
        return "Workspace usage limit reached"
    default:
        return "Rate limit reached"
    }
}

// MARK: - Cost blocks (Codex and Claude)

/// Everything the local-log scan adds to a provider card: cost tiles, the daily
/// chart, top models, the activity line and the price/footnote notes. Both cards
/// build it from the same summary shape so they cannot drift apart.
///
/// `pricing` says why dollar figures are missing when `summary` was aggregated
/// without a price book. Token counts always show; a dollar figure is never invented.
private func costBlocks(_ summary: CodexSummary, source: String, pricing: PricingStatus, now: Date,
                        calendar: Calendar, locale: Locale, collapsed: Set<String>) -> [UsageCardBlock] {
    var blocks: [UsageCardBlock] = []
    // One toggle for the whole stats area, notes included: they describe the
    // stats, so they hide with them. A card with no activity has no toggle and
    // always shows its notes. Failures are never hidden: they live in the Issues section.
    var isCollapsed = false
    if summary.lastActivity != nil {
        isCollapsed = collapsed.contains(CardSection.stats)
        blocks.append(.sectionHeader(section: CardSection.stats, title: "Stats", collapsed: isCollapsed))
        if !isCollapsed {
            blocks.append(.stats(usageStats(summary)))
            if summary.pricesAvailable, summary.last30DaysCost > 0, !summary.daily.isEmpty {
                blocks.append(.dailyChart(usageDailyChart(summary, calendar: calendar, locale: locale)))
            }
            // Without prices every row would read "no price", which blames the models.
            if summary.pricesAvailable, !summary.perModel.isEmpty {
                blocks.append(.breakdown(usageModelBreakdown(summary.perModel)))
            }
        }
    }
    if isCollapsed { return blocks }
    blocks.append(.note(activityNote(summary, source: source, now: now)))
    if !summary.pricesAvailable {
        blocks.append(.note(pricing == .unavailable ? "Pricing unavailable" : "Loading prices…"))
    } else if summary.unpricedModelCount > 0 {
        let n = summary.unpricedModelCount
        blocks.append(.note(n == 1 ? "1 model has no known price" : "\(n) models have no known price"))
    }
    // The logs only exist on this Mac: usage from another machine is not counted.
    blocks.append(.note("Estimated from \(source) logs on this Mac"))
    blocks.append(.note("Costs are API-equivalent estimates (standard tier)"))
    return blocks
}

/// ChatGPT spend control, in credits or dollars. Pace uses the exact used/limit ratio, not
/// the rounded percent: with credits, 4,279 of 4,300 rounds to "100%" but still has hours of
/// runway. A dollar limit reads like Claude's "Monthly spend" meter (remaining, used of limit)
/// so the two meters with that title look the same.
private func spendControlMeter(_ plan: CodexPlanUsage, now: Date, calendar: Calendar,
                               locale: Locale, workingDays: WorkingDaysSettings) -> UsageMeter {
    let exact = plan.limitAmount > 0 ? plan.usedAmount / plan.limitAmount * 100 : Double(plan.usedPercent)
    let pace = monthlyPace(usedPercent: exact, resetsAt: plan.resetsAt, now: now,
                           periodCalendar: calendar, localCalendar: calendar, workingDays: workingDays)
    func amount(_ value: Double) -> String { plan.formatAmount(value, locale: locale) }
    let title: String, subtitle: String, valueText: String
    switch plan.unit {
    case .usd:
        title = "Monthly spend"
        subtitle = "\(amount(max(0, plan.remainingAmount))) remaining"
        valueText = "\(amount(plan.usedAmount)) of \(amount(plan.limitAmount))"
    case .credits, .unrecognized:
        title = plan.unit == .credits ? "Monthly credits" : "Monthly limit"
        subtitle = "\(amount(plan.usedAmount)) / \(amount(plan.limitAmount))"
        valueText = "\(plan.usedPercent)% used"
    }
    return UsageMeter(
        title: title, subtitle: subtitle, valueText: valueText, fillPercent: plan.usedPercent,
        severity: plan.reached ? .critical : UsageSeverity(band(forPercent: plan.usedPercent)),
        paceMarkerPercent: pace?.expectedPercent,
        detail: resetSentence(plan.resetsAt, now: now, calendar: calendar, locale: locale),
        status: paceStatus(pace: pace, usedPercent: exact, limitReached: plan.reached, now: now))
}

/// The personal budget, used only when OpenAI reports no limit at all. The
/// subtitle says it is a target so it is never read as a provider cap, and the
/// verdict is in dollars because that is the unit the target was chosen in.
private func budgetMeter(summary: CodexSummary, budget: Double, now: Date,
                         calendar: Calendar, locale: Locale) -> UsageMeter {
    let spent = summary.monthToDateCost
    let reset = startOfNextMonth(after: now, calendar: calendar)
    var pace: UsagePace?
    if let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) {
        pace = usagePace(usedPercent: budget > 0 ? spent / budget * 100 : 0,
                         windowStart: monthStart, resetsAt: reset, now: now)
    }
    let severity = UsageSeverity(budgetBand(monthCost: spent, budget: budget))
    let status: UsageStatusText?
    if budget > 0, spent > budget {
        status = UsageStatusText("\(budgetDollars(spent - budget)) over budget", severity)
    } else if budget > 0, let pace, pace.projectedPercent != nil, pace.elapsedFraction > 0 {
        // Dollar projection straight from month-to-date spend, so a month that
        // will overshoot says by how much (the percent projection caps at 100).
        let projected = spent / pace.elapsedFraction
        status = UsageStatusText("~\(budgetDollars(projected)) by month end",
                                 projected > budget ? .warning : .normal)
    } else {
        status = nil
    }
    return UsageMeter(
        title: "Monthly budget", subtitle: "personal target",
        valueText: "\(formatCost(spent, lowerBound: summary.monthToDateHasUnpriced)) of \(formatCost(budget))",
        fillPercent: budgetFillPercent(monthCost: spent, budget: budget),
        severity: severity, paceMarkerPercent: pace?.expectedPercent,
        detail: resetSentence(reset, now: now, calendar: calendar, locale: locale),
        status: status)
}

/// Budget verdicts round to whole dollars from $10 up: "$68 over budget" reads
/// as a number, "$68.0 over budget" as a measurement nobody made.
private func budgetDollars(_ dollars: Double) -> String {
    dollars < 10 ? formatCost(dollars) : String(format: "$%.0f", dollars.rounded())
}

private func usageStats(_ s: CodexSummary) -> [UsageStat] {
    func tokens(_ n: Int) -> String { "\(formatTokens(n)) tokens" }
    func cost(_ dollars: Double, _ unpriced: Bool) -> String {
        s.pricesAvailable ? formatCost(dollars, lowerBound: unpriced) : "–"
    }
    return [
        UsageStat(label: "Today", value: cost(s.todayCost, s.todayHasUnpriced), detail: tokens(s.todayTotal)),
        UsageStat(label: "7 days", value: cost(s.last7DaysCost, s.last7DaysHasUnpriced), detail: tokens(s.last7DaysTotal)),
        UsageStat(label: "30 days", value: cost(s.last30DaysCost, s.last30DaysHasUnpriced), detail: tokens(s.last30DaysTotal)),
        UsageStat(label: "This month", value: cost(s.monthToDateCost, s.monthToDateHasUnpriced), detail: tokens(s.monthToDateTotal)),
    ]
}

private func usageDailyChart(_ s: CodexSummary, calendar: Calendar, locale: Locale) -> UsageDailyChart {
    let values = s.daily.map(\.cost)
    let dayFmt = DateFormatter()
    dayFmt.locale = locale
    dayFmt.timeZone = calendar.timeZone
    dayFmt.setLocalizedDateFormatFromTemplate("EEEMMMd")
    let tooltips = s.daily.map {
        "\(dayFmt.string(from: $0.day)): \(formatCost($0.cost, lowerBound: s.last30DaysHasUnpriced)) · \(formatTokens($0.totalTokens)) tokens"
    }
    let peak = values.indices.max { values[$0] < values[$1] }
    let peakValue = peak.map { values[$0] } ?? 0
    let average = s.last30DaysCost / Double(max(1, values.count))
    // Daily figures carry no unpriced flag of their own, so the 30-day one covers them.
    let lowerBound = s.last30DaysHasUnpriced
    return UsageDailyChart(
        title: "Daily cost", subtitle: "last 30 days", trailing: "avg \(formatCost(average, lowerBound: lowerBound))/day",
        values: values, tooltips: tooltips,
        startLabel: s.daily.first.map { shortDayText($0.day, calendar: calendar, locale: locale) } ?? "",
        endLabel: "Today",
        peakIndex: peakValue > 0 ? peak : nil,
        peakLabel: peakValue > 0 ? formatCost(peakValue, lowerBound: lowerBound) : nil)
}

/// Top four models by 7-day cost; the tail folds into one "Other" row rather
/// than growing the menu for every model a session ever touched.
private func usageModelBreakdown(_ models: [CodexModelUsage]) -> UsageBreakdown {
    var rows: [(name: String, cost: Double?, lowerBound: Bool, tokens: Int)] = models.prefix(4).map {
        ($0.model, $0.cost, false, $0.totalTokens)
    }
    let tail = models.dropFirst(4)
    if !tail.isEmpty {
        // The folded row is a lower bound when any folded model has no price.
        let priced = tail.compactMap(\.cost)
        rows.append(("Other (\(tail.count))", priced.isEmpty ? nil : priced.reduce(0, +),
                     priced.count < tail.count, tail.reduce(0) { $0 + $1.totalTokens }))
    }
    let maxCost = rows.compactMap(\.cost).max() ?? 0
    return UsageBreakdown(title: "Top models", subtitle: "last 7 days", rows: rows.map { row in
        let fraction = row.cost.map { maxCost > 0 ? $0 / maxCost : 0 } ?? 0
        // No price: show the tokens and say why there is no dollar figure.
        let value = row.cost.map { "\(formatCost($0, lowerBound: row.lowerBound)) · \(formatTokens(row.tokens))" }
            ?? "no price · \(formatTokens(row.tokens))"
        return UsageBreakdownRow(name: row.name, fraction: fraction, value: value)
    })
}

private func activityNote(_ s: CodexSummary, source: String, now: Date) -> String {
    guard let last = s.lastActivity else { return "No \(source) activity in the last 30 days" }
    let sessions: String
    switch s.sessionsToday {
    case 0:  sessions = "No sessions today"
    case 1:  sessions = "1 session today"
    default: sessions = "\(s.sessionsToday) sessions today"
    }
    return "\(sessions) · last active \(relativeAgo(last, now: now))"
}
