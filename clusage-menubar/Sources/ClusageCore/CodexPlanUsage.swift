/// CodexPlanUsage.swift — model + parsing for ChatGPT's Codex usage endpoint.
///
/// GET https://chatgpt.com/backend-api/wham/usage (the same internal endpoint
/// the ChatGPT Codex usage page calls) reports, for workspaces with spend
/// controls enabled, a monthly per-user limit, in credits or dollars:
///
///   {"plan_type":"business", ...,
///    "spend_control":{"reached":false,"individual_limit":{
///       "source":"workspace_spend_controls",
///       "limit":"4300","used":"3604.34","remaining":"695.65",
///       "used_percent":84,"remaining_percent":16,
///       "reset_after_seconds":380033,"reset_at":1788220801}}}
///
/// The same response carries the account's rate-limit windows, populated on Plus/Pro
/// (null `rate_limit` on business plans), which `CodexLimitStatus.parse(whamUsage:)` reads:
///
///   {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
///      "primary_window":{"used_percent":32,"limit_window_seconds":18000,"reset_at":1797225082},
///      "secondary_window":{"used_percent":15,"limit_window_seconds":604800,"reset_at":1797656504}},
///    "credits":{"has_credits":false,"balance":"0"},"rate_limit_reached_type":null,
///    "spend_control":{"reached":false,"individual_limit":null}}
///
/// This gives Codex a true percent-of-limit gauge, matching how the Claude
/// column works. Note limit/used/remaining are JSON *strings*; percents are
/// numbers; reset_at is epoch seconds. Undocumented internal endpoint (same
/// gray area as the claude.ai usage endpoint) — parse defensively and degrade
/// to the dollar-budget barometer when absent.
///
/// The limit may also carry `"unit":"usd"` (seen with `source: group_based_spend_controls`),
/// meaning the amounts are dollars; an absent unit or `"credit"` means credits. Any other
/// unit is kept but not labelled: the gauge, pace and reset do not depend on the unit, so
/// the card shows the amounts as plain numbers ("X / Y"). The Codex client instead drops the
/// whole limit for an unknown unit (see
/// https://github.com/openai/codex/blob/986dc881/codex-rs/backend-client/src/client.rs,
/// `map_individual_limit`; the `unit` field was added to the client schema in that commit,
/// 2026-12-02); we keep the limit so a "limit reached" block is not hidden.

import Foundation

/// The unit of a spend-control limit (`individual_limit.unit`).
public enum CodexLimitUnit: Equatable, Sendable {
    /// Absent, null, empty or `"credit"`.
    case credits
    /// `"usd"`.
    case usd
    /// Any other value, including a non-string one: the limit is kept and its amounts are shown
    /// as plain numbers rather than mislabelled.
    case unrecognized

    /// Matched case-insensitively, a superset of the Codex client's exact match.
    init(json value: Any?) {
        guard let value, !(value is NSNull) else { self = .credits; return }
        guard let s = value as? String else { self = .unrecognized; return }
        switch s.lowercased() {
        case "", "credit": self = .credits
        case "usd": self = .usd
        default: self = .unrecognized
        }
    }
}

/// Monthly spend-control state (limit in credits, or dollars when `unit` is `.usd`)
/// for the signed-in Codex user.
public struct CodexPlanUsage: Equatable, Sendable {
    /// Amounts are in `unit`.
    public let limitAmount: Double
    public let usedAmount: Double
    public let remainingAmount: Double
    /// 0–100 as reported (clamped).
    public let usedPercent: Int
    public let resetsAt: Date?
    /// True when the spend control is currently blocking usage.
    public let reached: Bool
    /// Top-level plan_type ("business", "plus", …), shown as the dropdown badge.
    public let planType: String?
    public let unit: CodexLimitUnit

    /// Largest amount `parse` accepts. WHY: real limits are far below this, and staying under
    /// Int.max (~9.2e18) keeps the menu bar's Int conversions from trapping on a bogus value.
    static let maxAmount = 1e15

    public init(limitAmount: Double, usedAmount: Double, remainingAmount: Double,
                usedPercent: Int, resetsAt: Date?, reached: Bool, planType: String? = nil,
                unit: CodexLimitUnit = .credits) {
        self.limitAmount = limitAmount
        self.usedAmount = usedAmount
        self.remainingAmount = remainingAmount
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.reached = reached
        self.planType = planType
        self.unit = unit
    }

    /// An amount in the limit's unit. Dollars: "$1.46" (exact). Credits: a whole number. An
    /// unrecognized unit: a plain number with up to 2 decimals. `whole` rounds to whole units
    /// without grouping ("$1000", "4300") for the menu bar, where width is scarce. Non-finite
    /// values render as "–".
    public func formatAmount(_ value: Double, locale: Locale = .autoupdatingCurrent, whole: Bool = false) -> String {
        guard value.isFinite else { return "–" }
        let fraction: (min: Int, max: Int)
        switch unit {
        case .usd: fraction = whole ? (0, 0) : (2, 2)
        case .credits: fraction = (0, 0)
        case .unrecognized: fraction = (0, whole ? 0 : 2)
        }
        return formatLocalizedNumber(value, currencyCode: unit == .usd ? "USD" : nil,
                                     minFractionDigits: fraction.min, maxFractionDigits: fraction.max,
                                     grouping: !whole, locale: locale)
    }

    /// What a wham/usage body says about the spend control.
    public enum ParseOutcome: Equatable, Sendable {
        case parsed(CodexPlanUsage)
        /// The plan genuinely has no per-user limit (`spend_control` or
        /// `individual_limit` absent or null) in a body that carries `plan_type`.
        /// Not a failure.
        case noSpendControl
        /// A limit is present but unreadable, or the body is not the expected JSON.
        /// A changed response shape must not look like a plan without a limit.
        case badShape
    }

    /// Parse the wham/usage response body. Returns nil when no usable limit is
    /// present (either `noSpendControl` or `badShape`); callers that need to tell
    /// them apart use `parseOutcome`.
    public static func parse(_ body: Data) -> CodexPlanUsage? {
        if case .parsed(let usage) = parseOutcome(body) { return usage }
        return nil
    }

    public static func parseOutcome(_ body: Data) -> ParseOutcome {
        guard let doc = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return .badShape }
        // "No spend control" is only believable from a body that is recognisably a
        // usage response. `{}` or an error envelope returned with HTTP 200 would
        // otherwise clear a workspace limit that is still in force and silently
        // fall back to the personal budget.
        let isUsageResponse = doc["plan_type"] is String
        guard let rawSpend = doc["spend_control"], !(rawSpend is NSNull) else {
            return isUsageResponse ? .noSpendControl : .badShape
        }
        guard let spend = rawSpend as? [String: Any] else { return .badShape }
        guard let rawLimit = spend["individual_limit"], !(rawLimit is NSNull) else {
            return isUsageResponse ? .noSpendControl : .badShape
        }
        guard let limit = rawLimit as? [String: Any] else { return .badShape }

        // limit/used/remaining arrive as strings; be tolerant of numbers too. "nan"/"inf" parse
        // as Doubles, so finiteness is checked along with the size bound.
        func amount(_ key: String) -> Double? {
            let value: Double?
            if let s = limit[key] as? String { value = Double(s) }
            else if let n = limit[key] as? NSNumber { value = n.doubleValue }
            else { value = nil }
            guard let value, value.isFinite, abs(value) <= maxAmount else { return nil }
            return value
        }
        guard let limitAmount = amount("limit"), let usedAmount = amount("used") else { return .badShape }

        let remaining = amount("remaining") ?? max(0, limitAmount - usedAmount)
        let percent: Int
        if let p = limit["used_percent"] as? NSNumber {
            percent = clampPercent(Int(p.doubleValue.rounded()))
        } else if limitAmount > 0 {
            percent = clampPercent(Int((usedAmount / limitAmount * 100).rounded()))
        } else {
            percent = 0
        }

        var resetsAt: Date?
        if let epoch = limit["reset_at"] as? NSNumber {
            resetsAt = Date(timeIntervalSince1970: epoch.doubleValue)
        }

        return .parsed(CodexPlanUsage(
            limitAmount: limitAmount,
            usedAmount: usedAmount,
            remainingAmount: remaining,
            usedPercent: percent,
            resetsAt: resetsAt,
            reached: (spend["reached"] as? Bool) ?? false,
            planType: (doc["plan_type"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            unit: CodexLimitUnit(json: limit["unit"])))
    }
}

extension CodexLimitStatus {
    /// Account-wide limits from the wham/usage response body. Returns nil unless the body is a
    /// JSON object carrying `plan_type`: an empty object or an error envelope sent with HTTP 200
    /// would otherwise replace the log's limits with empty ones.
    ///
    /// WHY the server and not the session logs: the logs hold the limits as of the last turn
    /// this Mac's Codex CLI ran, so they go stale whenever the account is used elsewhere
    /// (ChatGPT, another machine, another client signed in with the same account) or Codex sits
    /// idle past a window reset.
    public static func parse(whamUsage body: Data) -> CodexLimitStatus? {
        guard let doc = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              doc["plan_type"] is String
        else { return nil }
        let rateLimit = doc["rate_limit"] as? [String: Any]
        let credits = doc["credits"] as? [String: Any]
        let windows = codexLimitWindows(rateLimit?["primary_window"], rateLimit?["secondary_window"])
        // `limit_reached` can be set with no kind to go with it.
        let reachedKind = codexReachedKind(doc["rate_limit_reached_type"])
            ?? (rateLimit?["limit_reached"] as? Bool == true ? "rate_limit_reached" : nil)
        return CodexLimitStatus(
            planType: (doc["plan_type"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            hasCredits: codexHasCredits(credits),
            // Same rule as the log parser: a numeric balance only. Plus sends the string "0".
            creditBalance: (credits?["balance"] as? NSNumber)?.doubleValue,
            spendControlReached: (doc["spend_control"] as? [String: Any])?["reached"] as? Bool,
            rateLimitReachedType: reachedKind,
            primaryUsedPercent: windows.session.percent,
            primaryResetsAt: windows.session.reset,
            secondaryUsedPercent: windows.weekly.percent,
            secondaryResetsAt: windows.weekly.reset)
    }
}
