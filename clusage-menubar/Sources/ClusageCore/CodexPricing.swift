/// CodexPricing.swift — token → dollar estimation for Codex usage, budget bands
/// and cost formatting.
///
/// Codex business/credit plans never report a balance or limit window to the
/// client (rate_limits.primary/secondary and credits.balance are null in every
/// session log), so the app estimates spend instead: tokens priced at the
/// standard API tier from the live LiteLLM price book (see PriceBook.swift).
/// Credit-plan internal rates may differ — treat the output as an
/// "API-equivalent" estimate, not a bill.

import Foundation

/// Estimated dollar cost of one turn, or nil when the price book has no price
/// for the turn's model (or there is no price book yet). `input_tokens`
/// includes the cached portion, so the uncached remainder is billed at the
/// full input rate and the cached portion at the cache-read rate.
///
/// Ambient Codex Desktop sessions emit component-less lines (total_tokens set,
/// input/output zero); those totals are priced at the input rate — the
/// least-wrong single rate when the split is unknown.
public func costOfCodexTurn(_ t: CodexTurn, priceBook: PriceBook?) -> Double? {
    guard let p = priceBook?.price(forModel: t.model) else { return nil }
    if t.inputTokens == 0 && t.outputTokens == 0 && t.totalTokens > 0 {
        return Double(t.totalTokens) * p.input
    }
    return requestCost(p, input: t.inputTokens, cachedInput: t.cachedInputTokens,
                       output: t.outputTokens, cacheWrite5m: 0, cacheWrite1h: 0)
}

// MARK: - Monthly budget barometer

/// Fallback framing when no real monthly limit is reported: ~$100/month of
/// Codex is normal; over 2× that is heavy.
/// green = at or under budget · yellow = up to 2× budget · red = beyond 2×.
///
/// WHY a separate band function: the Claude gauges use `band(forPercent:)`
/// (70/90 thresholds on a hard limit). A self-chosen budget is a soft target,
/// so it gets its own, gentler thresholds instead of alarming at 70%.
public func budgetBand(monthCost: Double, budget: Double) -> Band {
    guard budget > 0 else { return .ok }
    switch monthCost / budget {
    case ...1.0:  return .ok
    case ...2.0:  return .warn
    default:      return .critical
    }
}

/// Gauge fill for the budget bar: percent of budget spent, capped at 100
/// (the band color, not the fill, signals overshoot).
public func budgetFillPercent(monthCost: Double, budget: Double) -> Int {
    guard budget > 0 else { return 0 }
    return min(100, Int((monthCost / budget * 100).rounded()))
}

// MARK: - Cost formatting

/// Compact dollar string: "$0.42", "$3.42" (<10: 2 decimals), "$12.4" (<100: 1
/// decimal), "$123" (≥100: whole dollars).
public func formatCost(_ dollars: Double) -> String {
    switch dollars {
    case ..<10:  return String(format: "$%.2f", dollars)
    case ..<100: return String(format: "$%.1f", dollars)
    default:     return String(format: "$%.0f", dollars.rounded())
    }
}

/// A dollar figure that may exclude models with no known price: those totals
/// are lower bounds, so they read "≥$1.05" instead of passing as exact.
public func formatCost(_ dollars: Double, lowerBound: Bool) -> String {
    lowerBound ? "≥" + formatCost(dollars) : formatCost(dollars)
}

// MARK: - Budget remaining (menu bar)

/// What the Remaining layout shows for the local dollar budget.
public struct BudgetRemaining: Equatable, Sendable {
    /// 0-100 bar fill; nil when it cannot be known.
    public let remaining: Int?
    /// "42% left", "$3.10 over" or "–" (without the reset countdown).
    public let text: String
}

/// Remaining budget from month-to-date spend. WHY nil when `monthHasUnpriced`:
/// the spend omits models with no price, so "100% left" for a month of entirely
/// unpriced usage would be false; the honest answer is "unknown". Past the budget
/// the answer is known even if the spend is a lower bound, and the overshoot
/// carries the "≥" prefix.
public func budgetRemaining(monthCost: Double, budget: Double, monthHasUnpriced: Bool) -> BudgetRemaining {
    if budget > 0, monthCost > budget {
        return BudgetRemaining(remaining: 0,
                               text: "\(formatCost(monthCost - budget, lowerBound: monthHasUnpriced)) over")
    }
    if monthHasUnpriced { return BudgetRemaining(remaining: nil, text: "–") }
    let left = 100 - budgetFillPercent(monthCost: monthCost, budget: budget)
    return BudgetRemaining(remaining: left, text: "\(left)% left")
}
