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

/// Monthly spend-control state (limit in credits, or dollars when `unit` is `usd`)
/// for the signed-in Codex user.
public struct CodexPlanUsage: Equatable, Sendable {
    public let limitCredits: Double
    public let usedCredits: Double
    public let remainingCredits: Double
    /// 0–100 as reported (clamped).
    public let usedPercent: Int
    public let resetsAt: Date?
    /// True when the spend control is currently blocking usage.
    public let reached: Bool
    /// Top-level plan_type ("business", "plus", …), shown as the dropdown badge.
    public let planType: String?
    /// `individual_limit.unit` as reported (`"usd"`, `"credit"`, or another value we cannot
    /// label); nil when absent or empty, which means credits. A non-string value is stored as
    /// "unknown". The *Credits field names above say credits for historical
    /// reasons; the values are in this unit.
    public let unit: String?

    public init(limitCredits: Double, usedCredits: Double, remainingCredits: Double,
                usedPercent: Int, resetsAt: Date?, reached: Bool, planType: String? = nil,
                unit: String? = nil) {
        self.limitCredits = limitCredits
        self.usedCredits = usedCredits
        self.remainingCredits = remainingCredits
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.reached = reached
        self.planType = planType
        self.unit = unit
    }

    /// True when the limit is denominated in US dollars rather than credits.
    public var isUSD: Bool { unit?.lowercased() == "usd" }

    /// A unit we cannot label (neither credits nor USD): amounts are shown as plain numbers.
    public var isUnrecognizedUnit: Bool {
        guard let u = unit?.lowercased() else { return false }
        return u != "credit" && u != "usd"
    }

    /// An amount in the limit's unit. Dollars: "$1.46" (exact); with `whole`, rounded to whole
    /// dollars (no cents, no grouping) for the menu bar. Credits: a whole number, grouped
    /// unless `whole`. An unrecognized unit shows a plain number (up to 2 decimals).
    /// Non-finite values render as "–".
    public func formatAmount(_ value: Double, locale: Locale = .autoupdatingCurrent, whole: Bool = false) -> String {
        guard value.isFinite else { return "–" }
        if isUSD {
            let f = NumberFormatter()
            f.locale = locale
            f.numberStyle = .currency
            f.currencyCode = "USD"
            f.minimumFractionDigits = whole ? 0 : 2
            f.maximumFractionDigits = whole ? 0 : 2
            if whole { f.usesGroupingSeparator = false }
            return f.string(from: NSNumber(value: whole ? value.rounded() : value)) ?? String(format: "$%.2f", value)
        }
        if isUnrecognizedUnit {
            let f = NumberFormatter()
            f.locale = locale
            f.numberStyle = .decimal
            f.minimumFractionDigits = 0
            f.maximumFractionDigits = whole ? 0 : 2
            if whole { f.usesGroupingSeparator = false }
            return f.string(from: NSNumber(value: whole ? value.rounded() : value)) ?? "\(value)"
        }
        return whole ? "\(Int(value.rounded()))" : formatTokensLong(Int(value.rounded()), locale: locale)
    }

    /// Parse the wham/usage response body. Returns nil when the response has
    /// no spend_control.individual_limit (plans without workspace spend
    /// controls) — callers fall back to the local dollar-budget barometer.
    public static func parse(_ body: Data) -> CodexPlanUsage? {
        guard let doc = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let spend = doc["spend_control"] as? [String: Any],
              let limit = spend["individual_limit"] as? [String: Any]
        else { return nil }

        // A unit other than credit/usd is kept and shown unlabelled; a non-string, non-null
        // value is recorded as "unknown" rather than silently read as credits.
        let rawUnit: String? = {
            guard let raw = limit["unit"], !(raw is NSNull) else { return nil }
            guard let s = raw as? String else { return "unknown" }
            return s.isEmpty ? nil : s
        }()

        // limit/used/remaining arrive as strings; be tolerant of numbers too.
        func credits(_ key: String) -> Double? {
            if let s = limit[key] as? String { return Double(s) }
            if let n = limit[key] as? NSNumber { return n.doubleValue }
            return nil
        }
        guard let limitCredits = credits("limit"),
              let usedCredits = credits("used"),
              limitCredits.isFinite, usedCredits.isFinite   // "nan"/"inf" parse as Doubles
        else { return nil }

        let remaining = credits("remaining").flatMap { $0.isFinite ? $0 : nil }
            ?? max(0, limitCredits - usedCredits)
        let percent: Int
        if let p = limit["used_percent"] as? NSNumber {
            percent = clampPercent(Int(p.doubleValue.rounded()))
        } else if limitCredits > 0 {
            percent = clampPercent(Int((usedCredits / limitCredits * 100).rounded()))
        } else {
            percent = 0
        }

        var resetsAt: Date?
        if let epoch = limit["reset_at"] as? NSNumber {
            resetsAt = Date(timeIntervalSince1970: epoch.doubleValue)
        }

        return CodexPlanUsage(
            limitCredits: limitCredits,
            usedCredits: usedCredits,
            remainingCredits: remaining,
            usedPercent: percent,
            resetsAt: resetsAt,
            reached: (spend["reached"] as? Bool) ?? false,
            planType: (doc["plan_type"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            unit: rawUnit)
    }
}
