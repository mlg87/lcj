/// UsageSnapshot.swift — model + JSON parsing for the claude.ai org-usage endpoint.
///
/// WHY pure functions only (no networking here): ClusageCore is a Foundation-only
/// library target so it can be used by both the app and the test runner without
/// pulling in AppKit or URLSession dependencies.

import Foundation

// MARK: - Model

/// One usage bucket (session / weekly-scoped / weekly-all).
public struct Bucket: Equatable, Sendable {
    /// 0–100, clamped and rounded from the API's `percent` (or `utilization`) field.
    public let percent: Int
    /// Parsed from `resets_at`; nil if absent or unparseable.
    public let resetsAt: Date?
    /// Display label: "5H" | "WEEK" | scoped model display_name uppercased (e.g. "FABLE").
    public let label: String

    public init(percent: Int, resetsAt: Date?, label: String) {
        self.percent = percent
        self.resetsAt = resetsAt
        self.label = label
    }
}

/// Monthly spend against a budget, from the `spend` object.
///
/// WHY this exists: usage-based (API-billed) orgs have no 5-hour/weekly plan
/// limits — every plan bucket is null and `limits` is empty — so `spend` is the
/// only usage signal the endpoint returns for them.
public struct Spend: Equatable, Sendable {
    /// Minor currency units (cents for USD): amount = minor / 10^exponent.
    public let usedMinor: Int
    public let limitMinor: Int
    public let currency: String
    public let exponent: Int

    public init(usedMinor: Int, limitMinor: Int, currency: String, exponent: Int) {
        self.usedMinor = usedMinor
        self.limitMinor = limitMinor
        self.currency = currency
        self.exponent = exponent
    }

    /// 0–100, rounded from the exact ratio rather than trusting the API's own `percent`.
    public var percent: Int {
        guard limitMinor > 0 else { return 0 }
        return clampPercent(Int((Double(usedMinor) / Double(limitMinor) * 100).rounded()))
    }

    /// Next budget reset: 00:00 UTC on the 1st of the next calendar month.
    ///
    /// WHY an assumption: the usage response carries no reset field. Anthropic's Spend Limits
    /// API docs state "monthly spend resets at 00:00 UTC on the first of each calendar month";
    /// we apply that to this endpoint's `spend` object, which reports the same budget.
    public func nextReset(after now: Date) -> Date? {
        startOfNextMonth(after: now, calendar: periodCalendar)
    }

    /// The calendar the budget period is measured in (UTC month boundaries).
    public var periodCalendar: Calendar { utcCalendar }

    /// Major-unit amount (dollars) for a minor-unit count.
    public func amount(_ minor: Int) -> Double {
        Double(minor) / pow(10, Double(exponent))
    }

    /// Localized amount in the budget's own currency ("€6.10"). `wholeUnits` rounds to whole
    /// major units without grouping ("$1000") for the menu bar, where cents are noise and width
    /// is scarce; the dropdown keeps exact amounts.
    public func formatted(_ minor: Int, locale: Locale = .autoupdatingCurrent, wholeUnits: Bool = false) -> String {
        let digits = wholeUnits ? 0 : max(0, exponent)
        return formatLocalizedNumber(amount(minor), currencyCode: currency, minFractionDigits: digits,
                                     maxFractionDigits: digits, grouping: !wholeUnits, locale: locale)
    }
}

/// One product's share of the current week's usage, from `seven_day_breakdown.rows[]`.
public struct WeekShare: Equatable, Sendable {
    /// `display_name` as claude.ai shows it ("Claude Code").
    public let name: String
    /// 0–100 share of this week's usage (`percent`), not of the limit.
    public let percent: Int

    public init(name: String, percent: Int) {
        self.name = name
        self.percent = percent
    }
}

private let numberFormatters = FormatterCache<NumberFormatter>()

/// Localized amount: in `currencyCode` when set ("€6.10"), else a plain number ("4,300").
/// Shared by Claude's spend budget and the Codex monthly limit so both read alike.
/// With `maxFractionDigits` 0 the value is rounded half away from zero first, like
/// `Double.rounded()`, instead of the formatter's half-even default ("$999.5" → "$1000").
/// `grouping: false` drops thousands separators for the menu bar, where width is scarce.
func formatLocalizedNumber(_ value: Double, currencyCode: String?, minFractionDigits: Int,
                           maxFractionDigits: Int, grouping: Bool, locale: Locale) -> String {
    let key = "\(locale.identifier)|\(currencyCode ?? "-")|\(minFractionDigits)|\(maxFractionDigits)|\(grouping)"
    let f = numberFormatters.get(key) {
        let f = NumberFormatter()
        f.locale = locale
        if let currencyCode {
            f.numberStyle = .currency
            f.currencyCode = currencyCode
        } else {
            f.numberStyle = .decimal
        }
        f.minimumFractionDigits = minFractionDigits
        f.maximumFractionDigits = maxFractionDigits
        f.usesGroupingSeparator = grouping
        return f
    }
    let shown = maxFractionDigits == 0 ? value.rounded() : value
    return f.string(from: NSNumber(value: shown)) ?? "\(shown)"
}

/// Usage buckets parsed from GET /api/organizations/{orgId}/usage.
public struct UsageSnapshot: Equatable, Sendable {
    /// limits[kind=="session"] or five_hour fallback.
    public let session: Bucket?
    /// limits[kind=="weekly_scoped"]; label from scope.model.display_name ?? "MODEL".
    public let weeklyScoped: Bucket?
    /// limits[kind=="weekly_all"] or seven_day fallback.
    public let weeklyAll: Bucket?
    /// Monthly budget for usage-based orgs; nil when the org has no enabled spend limit.
    public let spend: Spend?
    /// claude.ai's "This week's usage by product", in response order; empty when not reported.
    public let weekByProduct: [WeekShare]

    /// The budget to show INSTEAD of plan limits: non-nil only for a usage-based org with no
    /// plan bucket at all. Subscription (Pro/Max) orgs always have a session or weekly bucket,
    /// so this stays nil for them and the rolling 5-hour/weekly views are unchanged.
    /// Single source for the dropdown card and every menu bar style.
    public var spendOnly: Spend? {
        guard session == nil, weeklyAll == nil, weeklyScoped == nil else { return nil }
        return spend
    }

    /// A plan with weekly limits and no 5-hour session limit (the $200/mo plan, 2026-12).
    /// WHY read from the response every time: plans with a 5-hour limit list `session` in
    /// `limits[]` even while no session is active, so its absence identifies the plan shape
    /// and a plan change is picked up on the next refresh without any stored state.
    public var isWeeklyOnly: Bool { session == nil && (weeklyAll != nil || weeklyScoped != nil) }

    /// The weekly limit that stops the user first: the model-scoped one only when it is
    /// further along than the all-models one.
    public var bindingWeekly: Bucket? {
        switch (weeklyAll, weeklyScoped) {
        case let (all?, scoped?): return scoped.percent > all.percent ? scoped : all
        case let (all?, nil):     return all
        case let (nil, scoped?):  return scoped
        case (nil, nil):          return nil
        }
    }

    public init(session: Bucket?, weeklyScoped: Bucket?, weeklyAll: Bucket?, spend: Spend? = nil,
                weekByProduct: [WeekShare] = []) {
        self.session = session
        self.weeklyScoped = weeklyScoped
        self.weeklyAll = weeklyAll
        self.spend = spend
        self.weekByProduct = weekByProduct
    }

    /// Parse the raw response body. Returns nil on bad_shape.
    ///
    /// Primary source: `limits[]` array, keyed by `kind`.
    /// Fallback: `five_hour`/`seven_day` top-level objects (older response shape).
    /// nil iff session and weeklyAll are both missing after fallback — matches clud's
    /// bad_shape policy: the headline bar's absence means the response is unknown.
    /// One exception: a usage-based org (no plan keys at all: `limits` empty or absent,
    /// `five_hour`/`seven_day` null) with an enabled `spend` parses as spend-only.
    /// WHY require no plan keys: plan orgs can carry `spend` too, and a renamed limit
    /// kind must still surface as bad_shape instead of silently hiding their limits.
    public static func parse(_ body: Data) -> UsageSnapshot? {
        guard let doc = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return nil
        }
        let spend = parseSpend(doc["spend"])
        let weekByProduct = parseWeekByProduct(doc["seven_day_breakdown"])

        // -- Primary: limits[] --
        if let limits = doc["limits"] as? [[String: Any]], !limits.isEmpty {
            return plan(limits: limits, spend: spend, weekByProduct: weekByProduct)
        }

        // -- Fallback: five_hour / seven_day top-level objects --
        var session: Bucket?
        var weeklyAll: Bucket?

        if let fh = doc["five_hour"] as? [String: Any],
           let utilNum = fh["utilization"] as? NSNumber {
            let percent = clampPercent(Int(utilNum.doubleValue.rounded()))
            let resetsAt = parseResetDate(fh["resets_at"] as? String)
            session = Bucket(percent: percent, resetsAt: resetsAt, label: "5H")
        }

        if let sd = doc["seven_day"] as? [String: Any],
           let utilNum = sd["utilization"] as? NSNumber {
            let percent = clampPercent(Int(utilNum.doubleValue.rounded()))
            let resetsAt = parseResetDate(sd["resets_at"] as? String)
            weeklyAll = Bucket(percent: percent, resetsAt: resetsAt, label: "WEEK")
        }

        if session == nil && weeklyAll == nil {
            // Plan keys present but unparseable → bad_shape, even with spend.
            func present(_ key: String) -> Bool { doc[key] != nil && !(doc[key] is NSNull) }
            guard let spend, !present("five_hour"), !present("seven_day") else { return nil }
            return UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil, spend: spend)
        }
        return UsageSnapshot(session: session, weeklyScoped: nil, weeklyAll: weeklyAll, spend: spend,
                             weekByProduct: weekByProduct)
    }

    /// Parse `usage_report.rate_limits` from Claude Code. Its `limits[]` rows match the web
    /// endpoint's; a usage-based org has no rows and reports its budget in `extra_usage`.
    /// nil when there are neither rows nor a monthly cap, or the rows are unrecognised.
    static func parse(usageReportRateLimits rateLimits: [String: Any]) -> UsageSnapshot? {
        guard let limits = rateLimits["limits"] as? [[String: Any]] else { return nil }
        let spend = parseExtraUsage(rateLimits["extra_usage"])
        if !limits.isEmpty { return plan(limits: limits, spend: spend, weekByProduct: []) }
        return spend.map { UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil, spend: $0) }
    }

    /// A plan org's snapshot from a non-empty `limits[]`. nil (bad_shape) without a session
    /// or all-models week: spend can't stand in for limits that are there but unrecognised.
    private static func plan(limits: [[String: Any]], spend: Spend?, weekByProduct: [WeekShare]) -> UsageSnapshot? {
        var session: Bucket?
        var weeklyScoped: Bucket?
        var weeklyAll: Bucket?

        for entry in limits {
            guard let kind = entry["kind"] as? String else { continue }
            // JSONSerialization returns NSNumber for all JSON numbers.
            guard let percentNum = entry["percent"] as? NSNumber else { continue }

            let percent = clampPercent(Int(percentNum.doubleValue.rounded()))
            let resetsAt = parseResetDate(entry["resets_at"] as? String)

            switch kind {
            case "session":
                session = Bucket(percent: percent, resetsAt: resetsAt, label: "5H")
            case "weekly_all":
                weeklyAll = Bucket(percent: percent, resetsAt: resetsAt, label: "WEEK")
            case "weekly_scoped":
                // Label from scope.model.display_name; fall back to "MODEL".
                let displayName: String
                if let scope = entry["scope"] as? [String: Any],
                   let model = scope["model"] as? [String: Any],
                   let name = model["display_name"] as? String,
                   !name.isEmpty {
                    displayName = name.uppercased()
                } else {
                    displayName = "MODEL"
                }
                weeklyScoped = Bucket(percent: percent, resetsAt: resetsAt, label: displayName)
            default:
                break
            }
        }

        if session == nil && weeklyAll == nil { return nil }
        return UsageSnapshot(session: session, weeklyScoped: weeklyScoped, weeklyAll: weeklyAll, spend: spend,
                             weekByProduct: weekByProduct)
    }

    /// `extra_usage` amounts are in the currency's minor units (cents for USD).
    ///
    /// WHY `is_enabled` is ignored: it turns false once credits can't pay for requests,
    /// which is when a capped-out budget most needs to show.
    private static func parseExtraUsage(_ raw: Any?) -> Spend? {
        guard let obj = raw as? [String: Any],
              let limit = (obj["monthly_limit"] as? NSNumber)?.intValue, limit > 0,
              let used = (obj["used_credits"] as? NSNumber)?.doubleValue
        else { return nil }
        let currency = obj["currency"] as? String ?? "USD"
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return Spend(usedMinor: Int(used.rounded()), limitMinor: limit, currency: currency,
                     exponent: formatter.maximumFractionDigits)
    }

    /// `seven_day_breakdown.rows[]`; rows without a name or percent are skipped, not fatal:
    /// the breakdown is supplementary and must never turn a usable response into bad_shape.
    private static func parseWeekByProduct(_ raw: Any?) -> [WeekShare] {
        guard let obj = raw as? [String: Any], let rows = obj["rows"] as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let name = row["display_name"] as? String, !name.isEmpty,
                  let percent = row["percent"] as? NSNumber else { return nil }
            return WeekShare(name: name, percent: clampPercent(Int(percent.doubleValue.rounded())))
        }
    }

    /// `spend` is usable only when enabled and carrying both amounts with a positive limit.
    /// `used` is expressed in `limit`'s currency and exponent; a different currency is
    /// unusable, and a different exponent is rescaled so the two amounts compare.
    private static func parseSpend(_ raw: Any?) -> Spend? {
        guard let obj = raw as? [String: Any], (obj["enabled"] as? Bool) != false,
              let used = obj["used"] as? [String: Any],
              let limit = obj["limit"] as? [String: Any],
              var usedMinor = (used["amount_minor"] as? NSNumber)?.intValue,
              let limitMinor = (limit["amount_minor"] as? NSNumber)?.intValue, limitMinor > 0,
              let currency = limit["currency"] as? String,
              let exponent = (limit["exponent"] as? NSNumber)?.intValue, (0...9).contains(exponent)
        else { return nil }
        if let usedCurrency = used["currency"] as? String, usedCurrency != currency { return nil }
        if let usedExponent = (used["exponent"] as? NSNumber)?.intValue, usedExponent != exponent {
            guard (0...9).contains(usedExponent),
                  let rescaled = rescaleMinor(usedMinor, from: usedExponent, to: exponent) else { return nil }
            usedMinor = rescaled
        }
        return Spend(usedMinor: usedMinor, limitMinor: limitMinor, currency: currency, exponent: exponent)
    }

    /// Re-express a minor-unit amount at another exponent (61 at 1 → 610 at 2). nil on overflow.
    private static func rescaleMinor(_ minor: Int, from: Int, to: Int) -> Int? {
        var scale = 1
        for _ in 0..<abs(to - from) { scale *= 10 }
        if to > from {
            let (v, overflow) = minor.multipliedReportingOverflow(by: scale)
            return overflow ? nil : v
        }
        return Int((Double(minor) / Double(scale)).rounded())
    }
}

// MARK: - Date parsing

/// Parse an ISO 8601 date string from the API's `resets_at` field.
///
/// WHY strip fractional seconds: the API returns 6-digit fractional seconds
/// (e.g. "2026-07-11T02:00:00.156578+00:00") which ISO8601DateFormatter with
/// .withFractionalSeconds doesn't reliably handle on all OS versions. Strip the
/// fraction first, then parse with .withInternetDateTime (handles timezone offset).
public func parseResetDate(_ iso: String?) -> Date? {
    guard let iso else { return nil }
    // Strip fractional seconds: remove ".<digits>" before the timezone offset.
    let stripped = iso.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    let fmt = ISO8601DateFormatter()
    fmt.formatOptions = [.withInternetDateTime]
    return fmt.date(from: stripped)
}

// MARK: - Severity band

/// Color band for a usage percentage.
/// Thresholds copied from ClaudeUsageBar's green/yellow/red scheme.
public enum Band: Equatable, Sendable {
    case ok       // < 70
    case warn     // 70...89
    case critical // >= 90
}

/// Map a clamped percent value (0–100) to a severity band.
public func band(forPercent p: Int) -> Band {
    switch p {
    case ..<70:  return .ok
    case 70..<90: return .warn
    default:     return .critical
    }
}

// MARK: - Menu bar short label

/// Short label for the two-column menu bar grid. The grid uses 7pt labels per cell,
/// so long model names are abbreviated:
/// "5H" → "5H", "WEEK" → "WK", "FABLE" → "F", other models → first two characters.
public func menuBarShortLabel(_ label: String) -> String {
    switch label {
    case "5H":    return "5H"
    case "WEEK":  return "WK"
    case "FABLE": return "F"
    default:
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "–" : String(trimmed.prefix(2)).uppercased()
    }
}

// MARK: - Helpers (internal)

/// Clamp a percent value to 0...100.
func clampPercent(_ v: Int) -> Int { max(0, min(100, v)) }
