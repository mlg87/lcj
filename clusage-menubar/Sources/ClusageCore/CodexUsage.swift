/// CodexUsage.swift — pure parsing + aggregation for Codex CLI session logs.
///
/// Codex (OpenAI's CLI/desktop agent) writes one JSONL rollout file per session under
/// ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl. Each turn appends event lines:
///
///   {"type":"turn_context","payload":{"model":"gpt-5.6-luna", ...}}      ← model for
///   {"type":"event_msg","payload":{"type":"token_count","info":{           following turns
///     "total_token_usage": {...cumulative for the session...},
///     "last_token_usage":  {"input_tokens":N,"cached_input_tokens":N,
///                           "output_tokens":N,"total_tokens":N}, ...},
///     "rate_limits":{"primary":null,"secondary":null,
///                    "credits":{"has_credits":true,"balance":null}, ...}}
///
/// `last_token_usage` is the per-turn delta (verified: the deltas sum to
/// `total_token_usage`), so summing it across events gives tokens used in any
/// time window regardless of session boundaries.
///
/// WHY local files, not an API: on business/credit plans Codex exposes no
/// 5h/weekly percent windows (rate_limits.primary/secondary are null), so
/// token volume from local logs is the honest usage signal available. The
/// monthly spend-control gauge (CodexPlanUsage) layers on top when reported.
///
/// WHY in ClusageCore: pure Foundation so ClusageTests can exercise the parser
/// and aggregation without AppKit or filesystem access (same rule as UsageSnapshot).

import Foundation

// MARK: - Model

/// Token usage for one Codex turn (one `token_count` event line).
/// Codable so the app can persist parsed turns to a disk cache between launches.
public struct CodexTurn: Equatable, Sendable, Codable {
    public let timestamp: Date
    public let inputTokens: Int          // includes cachedInputTokens
    public let cachedInputTokens: Int
    public let outputTokens: Int
    public let totalTokens: Int          // input + output
    /// From the preceding turn_context line; nil when the session never named one.
    public let model: String?

    public init(timestamp: Date, inputTokens: Int, cachedInputTokens: Int,
                outputTokens: Int, totalTokens: Int, model: String? = nil) {
        self.timestamp = timestamp
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.model = model
    }
}

/// Plan/limit flags, from ChatGPT's wham/usage endpoint (`CodexLimitStatus.parse(whamUsage:)`)
/// or, when that fetch fails, the newest `rate_limits` payload in the local session logs.
/// Business/credit plans report no windows; Plus/Pro plans report the 5-hour and weekly ones.
public struct CodexLimitStatus: Equatable, Sendable, Codable {
    public let planType: String?
    public let hasCredits: Bool?
    /// Reported credit balance — null in every observed log; shown if it appears.
    public let creditBalance: Double?
    public let spendControlReached: Bool?
    public let rateLimitReachedType: String?
    /// primary window used_percent, if the backend ever populates it.
    public let primaryUsedPercent: Int?
    public let primaryResetsAt: Date?
    /// secondary window is the longer (normally weekly) Codex window.
    public let secondaryUsedPercent: Int?
    public let secondaryResetsAt: Date?

    public init(planType: String?, hasCredits: Bool?, creditBalance: Double?,
                spendControlReached: Bool?, rateLimitReachedType: String?,
                primaryUsedPercent: Int?, primaryResetsAt: Date? = nil,
                secondaryUsedPercent: Int? = nil, secondaryResetsAt: Date? = nil) {
        self.planType = planType
        self.hasCredits = hasCredits
        self.creditBalance = creditBalance
        self.spendControlReached = spendControlReached
        self.rateLimitReachedType = rateLimitReachedType
        self.primaryUsedPercent = primaryUsedPercent
        self.primaryResetsAt = primaryResetsAt
        self.secondaryUsedPercent = secondaryUsedPercent
        self.secondaryResetsAt = secondaryResetsAt
    }

    /// The 5-hour window, nil when not reported (business/credit plans).
    public var sessionBucket: Bucket? {
        primaryUsedPercent.map { Bucket(percent: $0, resetsAt: primaryResetsAt, label: "5H") }
    }

    /// The weekly window, nil when not reported (business/credit plans).
    public var weeklyBucket: Bucket? {
        secondaryUsedPercent.map { Bucket(percent: $0, resetsAt: secondaryResetsAt, label: "WEEK") }
    }

    /// True when any signal says usage is being blocked or capped right now.
    ///
    /// `has_credits: false` blocks only a plan with no rate-limit windows. Plus/Pro report it
    /// whenever no add-on credits were bought, because credits only extend usage past the
    /// windows, so a Plus account with most of its 5-hour window left is not "out of credits".
    public var isLimited: Bool {
        if spendControlReached == true { return true }
        if rateLimitReachedType != nil { return true }
        if hasCredits == false, primaryUsedPercent == nil, secondaryUsedPercent == nil { return true }
        return false
    }
}

/// Per-model rollup over the 7-day window, for the dropdown breakdown.
public struct CodexModelUsage: Equatable, Sendable {
    public let model: String
    public let totalTokens: Int
    /// nil when the model has no known price (or no price book exists yet).
    public let cost: Double?

    public init(model: String, totalTokens: Int, cost: Double?) {
        self.model = model
        self.totalTokens = totalTokens
        self.cost = cost
    }
}

/// One local calendar day of Codex usage, for the dropdown's daily chart.
public struct CodexDailyUsage: Equatable, Sendable {
    /// Local midnight that starts the day.
    public let day: Date
    public let totalTokens: Int
    public let cost: Double

    public init(day: Date, totalTokens: Int, cost: Double) {
        self.day = day
        self.totalTokens = totalTokens
        self.cost = cost
    }
}

/// Aggregated Codex usage over the scan window.
public struct CodexSummary: Equatable, Sendable {
    public let todayTotal: Int
    public let todayOutput: Int
    public let todayCost: Double
    public let last7DaysTotal: Int
    public let last7DaysOutput: Int
    public let last7DaysCost: Double
    /// Rolling 30-day window including today.
    public let last30DaysTotal: Int
    public let last30DaysCost: Double
    /// Calendar month-to-date — the budget barometer number.
    public let monthToDateTotal: Int
    public let monthToDateCost: Double
    /// 7-day per-model rollup, sorted by cost descending.
    public let perModel: [CodexModelUsage]
    /// Distinct session files that produced turns today.
    public let sessionsToday: Int
    /// Newest turn timestamp seen, nil when no turns parsed.
    public let lastActivity: Date?
    /// From the newest rate_limits payload in the window, nil when none seen.
    public let limitStatus: CodexLimitStatus?
    /// The rolling 30-day window one entry per local day, oldest first and
    /// today last; days without turns are zero rather than missing so a chart
    /// can index by position.
    public let daily: [CodexDailyUsage]
    /// False when there was no price book at aggregation time: every cost is
    /// then zero because nothing could be priced, not because nothing was spent.
    public let pricesAvailable: Bool
    /// Distinct models with no known price that appear in the 30-day or
    /// month-to-date windows. Always 0 without a price book.
    public let unpricedModelCount: Int
    /// A window is a lower bound when a turn in it has no known price.
    public let todayHasUnpriced: Bool
    public let last7DaysHasUnpriced: Bool
    public let last30DaysHasUnpriced: Bool
    public let monthToDateHasUnpriced: Bool

    public init(todayTotal: Int, todayOutput: Int, todayCost: Double,
                last7DaysTotal: Int, last7DaysOutput: Int, last7DaysCost: Double,
                last30DaysTotal: Int, last30DaysCost: Double,
                monthToDateTotal: Int, monthToDateCost: Double,
                perModel: [CodexModelUsage], sessionsToday: Int,
                lastActivity: Date?, limitStatus: CodexLimitStatus?,
                daily: [CodexDailyUsage] = [],
                pricesAvailable: Bool = false, unpricedModelCount: Int = 0,
                todayHasUnpriced: Bool = false, last7DaysHasUnpriced: Bool = false,
                last30DaysHasUnpriced: Bool = false, monthToDateHasUnpriced: Bool = false) {
        self.todayTotal = todayTotal
        self.todayOutput = todayOutput
        self.todayCost = todayCost
        self.last7DaysTotal = last7DaysTotal
        self.last7DaysOutput = last7DaysOutput
        self.last7DaysCost = last7DaysCost
        self.last30DaysTotal = last30DaysTotal
        self.last30DaysCost = last30DaysCost
        self.monthToDateTotal = monthToDateTotal
        self.monthToDateCost = monthToDateCost
        self.perModel = perModel
        self.sessionsToday = sessionsToday
        self.lastActivity = lastActivity
        self.limitStatus = limitStatus
        self.daily = daily
        self.pricesAvailable = pricesAvailable
        self.unpricedModelCount = unpricedModelCount
        self.todayHasUnpriced = todayHasUnpriced
        self.last7DaysHasUnpriced = last7DaysHasUnpriced
        self.last30DaysHasUnpriced = last30DaysHasUnpriced
        self.monthToDateHasUnpriced = monthToDateHasUnpriced
    }

    public static let empty = CodexSummary(
        todayTotal: 0, todayOutput: 0, todayCost: 0,
        last7DaysTotal: 0, last7DaysOutput: 0, last7DaysCost: 0,
        last30DaysTotal: 0, last30DaysCost: 0,
        monthToDateTotal: 0, monthToDateCost: 0,
        perModel: [], sessionsToday: 0, lastActivity: nil, limitStatus: nil)
}

// MARK: - Line parsing

/// Parse one JSONL line into a CodexTurn. Returns nil for any line that is not a
/// well-formed `token_count` event (cheap substring pre-filter belongs in the caller).
/// `model` is stamped by the caller from the most recent turn_context line.
public func parseCodexTokenCountLine(_ line: String, model: String? = nil) -> CodexTurn? {
    parseCodexLine(line, model: model)?.turn
}

/// Extract the model name from a `turn_context` line ("payload.model") or a
/// `session_meta` line ("payload.base_instructions.provenance.model" — the only
/// model reference in ambient Codex Desktop sessions, which never write a
/// turn_context). Returns nil for any other line shape.
public func parseCodexModelLine(_ line: String) -> String? {
    guard let data = line.data(using: .utf8),
          let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let payload = doc["payload"] as? [String: Any]
    else { return nil }

    switch doc["type"] as? String {
    case "turn_context":
        if let model = payload["model"] as? String, !model.isEmpty { return model }
    case "session_meta":
        if let model = payload["model"] as? String, !model.isEmpty { return model }
        if let bi = payload["base_instructions"] as? [String: Any],
           let prov = bi["provenance"] as? [String: Any],
           let model = prov["model"] as? String, !model.isEmpty {
            return model
        }
    default:
        break
    }
    return nil
}

/// Extract plan/limit flags from a `token_count` line's rate_limits payload.
/// Returns nil when the line has no rate_limits object.
public func parseCodexLimitStatus(_ line: String) -> CodexLimitStatus? {
    guard let payload = codexPayload(line),
          payload["type"] as? String == "token_count"
    else { return nil }
    return codexLimitStatus(payload: payload)
}

/// Everything one `token_count` line carries. Both halves are optional and
/// independent: a limits-only event (payload.info null) still reports
/// rate_limits, and a turn can appear on a line with no rate_limits block.
public struct CodexLineParse: Equatable, Sendable {
    public let turn: CodexTurn?
    public let limitStatus: CodexLimitStatus?

    public init(turn: CodexTurn?, limitStatus: CodexLimitStatus?) {
        self.turn = turn
        self.limitStatus = limitStatus
    }
}

/// Parse one `token_count` line, decoding its JSON exactly once.
///
/// WHY this exists alongside the single-purpose helpers below: the scanner needs
/// the timestamp, the token counts and the rate limits from the same line, and
/// calling the three helpers decoded the same JSON three times. It also reads
/// rate_limits independently of the turn, so a limits-only event no longer
/// silently drops spend_control_reached / rate_limit_reached_type.
/// Returns nil for any line that is not a well-formed token_count event.
public func parseCodexLine(_ line: String, model: String? = nil) -> CodexLineParse? {
    guard let doc = codexDocument(line) else { return nil }
    return parseCodexLine(document: doc, model: model)
}

private func parseCodexLine(document doc: [String: Any], model: String?) -> CodexLineParse? {
    guard let payload = doc["payload"] as? [String: Any],
          payload["type"] as? String == "token_count"
    else { return nil }

    var turn: CodexTurn?
    if let info = payload["info"] as? [String: Any],
       let last = info["last_token_usage"] as? [String: Any],
       let ts = parseCodexTimestamp(doc["timestamp"] as? String) {
        func num(_ key: String) -> Int { (last[key] as? NSNumber)?.intValue ?? 0 }
        turn = CodexTurn(
            timestamp: ts,
            inputTokens: num("input_tokens"),
            cachedInputTokens: num("cached_input_tokens"),
            outputTokens: num("output_tokens"),
            totalTokens: num("total_tokens"),
            model: model)
    }
    return CodexLineParse(turn: turn, limitStatus: codexLimitStatus(payload: payload))
}

/// Shared JSON decode: one line → top-level doc.
private func codexDocument(_ line: String) -> [String: Any]? {
    guard let data = line.data(using: .utf8),
          let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return doc
}

/// Shared JSON traversal: top-level doc → payload dict.
private func codexPayload(_ line: String) -> [String: Any]? {
    codexDocument(line)?["payload"] as? [String: Any]
}

private func codexLimitStatus(payload: [String: Any]) -> CodexLimitStatus? {
    guard let rl = payload["rate_limits"] as? [String: Any] else { return nil }

    let credits = rl["credits"] as? [String: Any]
    let windows = codexLimitWindows(rl["primary"], rl["secondary"])

    return CodexLimitStatus(
        planType: rl["plan_type"] as? String,
        hasCredits: codexHasCredits(credits),
        creditBalance: (credits?["balance"] as? NSNumber)?.doubleValue,
        spendControlReached: rl["spend_control_reached"] as? Bool,
        rateLimitReachedType: codexReachedKind(rl["rate_limit_reached_type"]),
        primaryUsedPercent: windows.session.percent,
        primaryResetsAt: windows.session.reset,
        secondaryUsedPercent: windows.weekly.percent,
        secondaryResetsAt: windows.weekly.reset
    )
}

/// `has_credits`, except that an unlimited balance can never be "out of credits".
func codexHasCredits(_ credits: [String: Any]?) -> Bool? {
    credits?["unlimited"] as? Bool == true ? true : credits?["has_credits"] as? Bool
}

/// The reached kind: an object `{"type": …}` on wham/usage, a bare string in the session
/// logs. "unknown" says nothing about whether anything is blocked.
func codexReachedKind(_ value: Any?) -> String? {
    let kind = (value as? [String: Any])?["type"] as? String ?? value as? String
    return kind == "unknown" ? nil : kind
}

/// The two windows as (5-hour, weekly). WHY by length and not only position: a plan with
/// only a weekly limit reports it as the primary window. A window with no recognised length
/// keeps its slot unless the other one claims it.
func codexLimitWindows(_ primary: Any?, _ secondary: Any?)
    -> (session: (percent: Int?, reset: Date?), weekly: (percent: Int?, reset: Date?)) {
    func isAbout(_ value: Any?, _ target: TimeInterval) -> Bool {
        guard let window = value as? [String: Any] else { return false }
        let seconds = (window["limit_window_seconds"] as? NSNumber)?.doubleValue
            ?? (window["window_minutes"] as? NSNumber).map { $0.doubleValue * 60 }
        return seconds.map { abs($0 - target) <= target * 0.05 } ?? false
    }
    let swapped = isAbout(primary, UsageWindow.week) && !isAbout(secondary, UsageWindow.week)
        || isAbout(secondary, UsageWindow.fiveHours) && !isAbout(primary, UsageWindow.fiveHours)
    let first = codexLimitWindow(primary), second = codexLimitWindow(secondary)
    return swapped ? (second, first) : (first, second)
}

/// One rate-limit window: `used_percent` (clamped) and its reset as epoch seconds. Accepts
/// both spellings: the wham/usage API says `reset_at`, the session logs say `resets_at`.
private func codexLimitWindow(_ value: Any?) -> (percent: Int?, reset: Date?) {
    guard let window = value as? [String: Any] else { return (nil, nil) }
    let percent = (window["used_percent"] as? NSNumber).map {
        clampPercent(Int($0.doubleValue.rounded()))
    }
    let reset = ((window["resets_at"] ?? window["reset_at"]) as? NSNumber).map {
        Date(timeIntervalSince1970: $0.doubleValue)
    }
    return (percent, reset)
}

/// Formatter construction dominates scan cost (~0.6 ms per call, once per
/// token_count line), so both configurations are built once. ISO8601DateFormatter
/// is safe to share for parsing as long as formatOptions is never mutated after
/// setup — which is why there are two instances rather than one that is retuned.
nonisolated(unsafe) private let codexISO8601WithFraction: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

nonisolated(unsafe) private let codexISO8601Plain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

/// Codex timestamps are ISO 8601 with milliseconds ("2026-08-26T19:34:20.829Z").
///
/// WHY not parseResetDate: that helper strips fractional seconds because the
/// claude.ai API emits 6-digit fractions ISO8601DateFormatter mishandles; Codex
/// emits 3-digit fractions that .withFractionalSeconds parses fine, and we want
/// millisecond precision preserved for ordering turns within a session.
public func parseCodexTimestamp(_ iso: String?) -> Date? {
    guard let iso else { return nil }
    // Fallback covers lines written without fractional seconds.
    return codexISO8601WithFraction.date(from: iso) ?? codexISO8601Plain.date(from: iso)
}

// MARK: - Aggregation

/// Aggregate turns (grouped per session file) into today / rolling-7-day /
/// rolling-30-day / month-to-date totals with API-equivalent dollar estimates.
///
/// A turn whose model has no price in `priceBook` adds tokens but no cost, and
/// marks every window containing it as a lower bound. There is no built-in table
/// and no default rate: a model is matched by exact name or exact name plus a
/// date suffix, otherwise it has no price.
///
/// - Parameter priceBook: nil while prices are still loading or unavailable.
///   Costs are then zero and `pricesAvailable` is false.
/// - Parameter turnsBySession: turns keyed by session file path (key only used to
///   count distinct sessions active today).
/// - Parameter limitStatus: newest plan/limit flags the scanner saw; passed through.
/// - Parameter now: injected for testability.
/// - Parameter calendar: injected for testability; callers use .current so "today"
///   follows the user's local midnight.
public func aggregateCodexUsage(
    turnsBySession: [String: [CodexTurn]],
    limitStatus: CodexLimitStatus? = nil,
    priceBook: PriceBook? = nil,
    now: Date = Date(),
    calendar: Calendar = .current
) -> CodexSummary {
    aggregateUsage(
        eventsBySession: turnsBySession,
        timestamp: { $0.timestamp },
        measure: { t in
            UsageMeasure(totalTokens: t.totalTokens, outputTokens: t.outputTokens, model: t.model,
                         cost: costOfCodexTurn(t, priceBook: priceBook))
        },
        limitStatus: limitStatus, pricesAvailable: priceBook != nil, now: now, calendar: calendar)
}

/// What the shared aggregation needs from one provider event.
struct UsageMeasure {
    let totalTokens: Int
    let outputTokens: Int
    let model: String?
    /// nil when the model has no known price.
    let cost: Double?
}

/// The windowing shared by the Codex and Claude summaries: today / rolling 7 days /
/// rolling 30 days / month to date, the 30-day daily series and the 7-day model
/// rollup. Providers differ only in how a log event becomes tokens and dollars.
///
/// WHY one implementation: the Claude card reuses the Codex card's tiles, chart
/// and breakdown, so both must be built from the same summary shape, and two copies
/// of the window arithmetic (DST days, future-dated lines, lower bounds) would drift.
func aggregateUsage<Event>(
    eventsBySession: [String: [Event]],
    timestamp: (Event) -> Date,
    measure: (Event) -> UsageMeasure,
    limitStatus: CodexLimitStatus?,
    pricesAvailable: Bool,
    now: Date,
    calendar: Calendar
) -> CodexSummary {
    let startOfToday = calendar.startOfDay(for: now)
    guard let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday),
          let monthWindowStart = calendar.date(byAdding: .day, value: -29, to: startOfToday),
          let monthStart = calendar.date(
              from: calendar.dateComponents([.year, .month], from: now))
    else {
        return .empty
    }

    var todayTotal = 0, todayOutput = 0
    var weekTotal = 0, weekOutput = 0
    var window30Total = 0, mtdTotal = 0
    var todayCost = 0.0, weekCost = 0.0, window30Cost = 0.0, mtdCost = 0.0
    var perModelTokens: [String: Int] = [:]
    var perModelCost: [String: Double] = [:]
    var unpricedModels = Set<String>()
    var todayUnpriced = false, weekUnpriced = false, window30Unpriced = false, mtdUnpriced = false
    var sessionsToday = 0
    var lastActivity: Date?

    // dayStarts[i] is local midnight of chart day i (0 = oldest, 29 = today,
    // 30 = tomorrow as the closing bound). Calendar arithmetic, not multiples of
    // 86_400, so a DST day is 23 or 25 hours and turns never slide a day.
    let dayStarts = (0...30).compactMap { calendar.date(byAdding: .day, value: $0, to: monthWindowStart) }
    var dailyTokens = [Int](repeating: 0, count: 30)
    var dailyCost = [Double](repeating: 0, count: 30)

    for (_, events) in eventsBySession {
        var sessionActiveToday = false
        for event in events {
            let at = timestamp(event)
            // WHY after the guard: a clock-skewed or mis-stamped future line
            // would otherwise report recent activity while every window shows
            // zero usage, making the "no activity" row untrustworthy.
            guard at <= now else { continue }
            let t = measure(event)
            if let la = lastActivity {
                if at > la { lastActivity = at }
            } else {
                lastActivity = at
            }
            let turnCost = t.cost
            let cost = turnCost ?? 0
            // Without a book nothing can be priced; that is reported once through
            // pricesAvailable, not as a lower bound on every window.
            let unpriced = pricesAvailable && turnCost == nil
            if unpriced && (at >= monthWindowStart || at >= monthStart) {
                unpricedModels.insert(t.model ?? "unknown")
            }
            if at >= monthWindowStart {
                window30Total += t.totalTokens
                window30Cost += cost
                if unpriced { window30Unpriced = true }
                if let day = chartDayIndex(at, dayStarts: dayStarts) {
                    dailyTokens[day] += t.totalTokens
                    dailyCost[day] += cost
                }
            }
            if at >= monthStart {
                mtdTotal += t.totalTokens
                mtdCost += cost
                if unpriced { mtdUnpriced = true }
            }
            if at >= weekStart {
                weekTotal += t.totalTokens
                weekOutput += t.outputTokens
                weekCost += cost
                if unpriced { weekUnpriced = true }
                let modelKey = t.model ?? "unknown"
                perModelTokens[modelKey, default: 0] += t.totalTokens
                if let turnCost { perModelCost[modelKey, default: 0] += turnCost }
            }
            if at >= startOfToday {
                todayTotal += t.totalTokens
                todayOutput += t.outputTokens
                todayCost += cost
                if unpriced { todayUnpriced = true }
                sessionActiveToday = true
            }
        }
        if sessionActiveToday { sessionsToday += 1 }
    }

    // Priced models by cost descending, then models with no price by tokens, so
    // a model with no cost never outranks one that has one.
    let perModel = perModelTokens.keys.map { model in
        CodexModelUsage(model: model,
                        totalTokens: perModelTokens[model] ?? 0,
                        cost: perModelCost[model])
    }.sorted { a, b in
        switch (a.cost, b.cost) {
        case let (x?, y?): return x != y ? x > y : a.model < b.model
        case (_?, nil):    return true
        case (nil, _?):    return false
        case (nil, nil):   return a.totalTokens != b.totalTokens ? a.totalTokens > b.totalTokens : a.model < b.model
        }
    }

    let daily = dayStarts.count == 31
        ? (0..<30).map { CodexDailyUsage(day: dayStarts[$0], totalTokens: dailyTokens[$0], cost: dailyCost[$0]) }
        : []

    return CodexSummary(
        todayTotal: todayTotal, todayOutput: todayOutput, todayCost: todayCost,
        last7DaysTotal: weekTotal, last7DaysOutput: weekOutput, last7DaysCost: weekCost,
        last30DaysTotal: window30Total, last30DaysCost: window30Cost,
        monthToDateTotal: mtdTotal, monthToDateCost: mtdCost,
        perModel: perModel, sessionsToday: sessionsToday,
        lastActivity: lastActivity, limitStatus: limitStatus,
        daily: daily,
        pricesAvailable: pricesAvailable, unpricedModelCount: unpricedModels.count,
        todayHasUnpriced: todayUnpriced, last7DaysHasUnpriced: weekUnpriced,
        last30DaysHasUnpriced: window30Unpriced, monthToDateHasUnpriced: mtdUnpriced)
}

/// Index of the chart day containing `date`, by binary search over the 31
/// midnights (cheaper than a Calendar call per turn on a cold scan of
/// hundreds of thousands of turns). nil outside the window.
private func chartDayIndex(_ date: Date, dayStarts: [Date]) -> Int? {
    guard dayStarts.count == 31, date >= dayStarts[0], date < dayStarts[30] else { return nil }
    var lo = 0, hi = 30   // invariant: dayStarts[lo] <= date < dayStarts[hi]
    while hi - lo > 1 {
        let mid = (lo + hi) / 2
        if dayStarts[mid] <= date { lo = mid } else { hi = mid }
    }
    return lo
}

// MARK: - Token count formatting

/// Compact token count for the menu bar: 950 → "950", 12_345 → "12.3K",
/// 3_456_789 → "3.5M", 1_234_567_890 → "1.2B". One decimal, trailing ".0" dropped.
public func formatTokens(_ n: Int) -> String {
    let v = Double(n)
    func scaled(_ divisor: Double, _ suffix: String) -> String {
        let s = v / divisor
        // One decimal below 100 of a unit, whole numbers above ("99.5K" but "123K").
        let str = s < 100 ? String(format: "%.1f", s) : String(format: "%.0f", s)
        let trimmed = str.hasSuffix(".0") ? String(str.dropLast(2)) : str
        return trimmed + suffix
    }
    switch n {
    case ..<1_000:         return "\(n)"
    case ..<1_000_000:     return scaled(1_000, "K")
    case ..<1_000_000_000: return scaled(1_000_000, "M")
    default:               return scaled(1_000_000_000, "B")
    }
}

/// Full-precision grouped count for dropdown rows: 3456789 → "3,456,789".
///
/// Locale is injected for the same reason as the reset-time formatters: grouping
/// separators are locale-specific ("3.456.789" on de_DE), so tests pin a locale
/// while callers take the user's.
public func formatTokensLong(_ n: Int, locale: Locale = .autoupdatingCurrent) -> String {
    let fmt = NumberFormatter()
    fmt.numberStyle = .decimal
    fmt.locale = locale
    return fmt.string(from: NSNumber(value: n)) ?? "\(n)"
}
