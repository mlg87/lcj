/// Issues.swift — one place where every data source reports that it is failing.
///
/// Each lane (Claude usage fetch, Codex limit fetch, the two log scans, the price
/// fetch) reports a failure or a success after every attempt. The center decides
/// what is worth showing: a transient failure (network error, timeout, 5xx) has to
/// repeat before it raises an issue, so one dropped request after sleep does not
/// light the menu bar badge, while failures the user has to act on (rejected
/// cookie, missing token, a changed response shape) raise immediately.
///
/// Pure value logic so the test runner can pin the debounce and ordering rules.

import Foundation

public enum IssueSource: String, Sendable {
    case claudeUsage, codexLimit, codexScan, claudeScan, pricing
}

/// `warning`: degraded but still showing last-good data or estimates.
/// `error`: nothing usable to show. Declaration order is the ordering
/// (`warning < error`).
public enum IssueSeverity: Comparable, Sendable {
    case warning, error
}

public struct Issue: Equatable, Sendable {
    public let source: IssueSource
    public let severity: IssueSeverity
    public let title: String
    /// One line saying what to do about it.
    public let detail: String?
    /// When this source first started failing; kept while the failure continues.
    public let since: Date

    public init(source: IssueSource, severity: IssueSeverity, title: String, detail: String?, since: Date) {
        self.source = source
        self.severity = severity
        self.title = title
        self.detail = detail
        self.since = since
    }
}

public struct IssueCenter: Sendable {
    /// Consecutive failures a transient source must reach before it raises.
    public static let transientThreshold = 2

    private var raised: [IssueSource: Issue] = [:]
    private var failureCounts: [IssueSource: Int] = [:]

    public init() {}

    /// Record one failed attempt. A raised issue is replaced by the latest wording
    /// but keeps its original `since`.
    public mutating func reportFailure(_ source: IssueSource, transient: Bool, severity: IssueSeverity,
                                       title: String, detail: String?, now: Date) {
        let count = (failureCounts[source] ?? 0) + 1
        failureCounts[source] = count
        guard !transient || count >= Self.transientThreshold else { return }
        raised[source] = Issue(source: source, severity: severity, title: title, detail: detail,
                               since: raised[source]?.since ?? now)
    }

    /// A successful attempt clears the source's issue and its failure count.
    public mutating func reportSuccess(_ source: IssueSource) {
        raised[source] = nil
        failureCounts[source] = nil
    }

    /// True after a transient failure that has not repeated often enough to raise.
    /// The caller keeps its last reading meanwhile: blanking it would show dashes
    /// with nothing in the Issues section to explain them.
    public func isDebouncing(_ source: IssueSource) -> Bool {
        raised[source] == nil && failureCounts[source] != nil
    }

    /// Worst first; ties by age (oldest first), then source name so the order is stable.
    public var issues: [Issue] {
        raised.values.sorted {
            if $0.severity != $1.severity { return $0.severity > $1.severity }
            if $0.since != $1.since { return $0.since < $1.since }
            return $0.source.rawValue < $1.source.rawValue
        }
    }

    public var worst: IssueSeverity? { raised.values.map(\.severity).max() }
}

// MARK: - Pricing

/// Cached prices stay silent for this long after the last successful check.
public let pricingStaleAfterDays = 3

/// A price book older than 3 days is worth a warning; up to then a failed
/// refresh is not (the prices barely move day to day).
public func pricingStaleness(fetchedAt: Date, now: Date) -> IssueSeverity? {
    now.timeIntervalSince(fetchedAt) > Double(pricingStaleAfterDays) * 86_400 ? .warning : nil
}

extension IssueCenter {
    /// Apply what a price refresh did. `fetchedAt` is the age of the book in use
    /// (nil when there is none). A failure with a recent book stays silent; with
    /// an old book it warns; with no book at all it is an error. Network errors
    /// and 5xx responses must repeat before they raise (see `PricingFailure`);
    /// anything else raises at once. A download that could not be saved warns
    /// even though the prices are in use.
    public mutating func reportPricing(_ outcome: PricingOutcome, fetchedAt: Date?, now: Date) {
        switch outcome {
        case .fresh, .notModified:
            reportSuccess(.pricing)
        case .cacheWriteFailed(let error):
            reportFailure(.pricing, transient: false, severity: .warning,
                          title: "Prices could not be saved",
                          detail: "Using the downloaded prices until quit; \(error)", now: now)
        case .failed(let failure):
            let advice = failure.suggestsNetworkCheck ? "; check your network connection" : ""
            guard let fetchedAt else {
                return reportFailure(.pricing, transient: failure.isTransient, severity: .error,
                                     title: "Pricing unavailable",
                                     detail: "Could not download model prices (\(failure.message)); costs show token counts only\(advice)",
                                     now: now)
            }
            guard pricingStaleness(fetchedAt: fetchedAt, now: now) != nil else { return reportSuccess(.pricing) }
            let days = Int(now.timeIntervalSince(fetchedAt) / 86_400)
            reportFailure(.pricing, transient: failure.isTransient, severity: .warning,
                          title: "Prices last updated \(days) days ago",
                          detail: "Cost estimates may be off (\(failure.message))\(advice)", now: now)
        }
    }
}

// MARK: - Failure wording

/// Whether a fetcher's failure reason is worth retrying before showing anything.
public func isTransientFailure(_ reason: String) -> Bool {
    reason == "network" || reason == "http_5xx"
}

/// Codex limit-fetch reasons (CodexPlanFetcher's vocabulary) as an issue title and
/// next step. nil for "no_spend_control": that plan has no monthly limit, which is
/// not a failure.
public func codexLimitFailureText(_ reason: String) -> (title: String, detail: String, severity: IssueSeverity)? {
    switch reason {
    case "no_spend_control": return nil
    case "no_token":  return ("Codex not signed in", "Sign in with the Codex CLI to show your monthly limit", .warning)
    case "http_401":  return ("Codex sign-in expired", "Run codex once to refresh it", .error)
    case "network":   return ("Codex limit fetch failed", "Network error; retrying on the next refresh", .warning)
    case "http_5xx":  return ("Codex limit fetch failed", "ChatGPT returned an error; retrying on the next refresh", .warning)
    case "bad_shape": return ("Unexpected Codex limit response", "The usage endpoint may have changed", .warning)
    default:          return ("Unexpected Codex limit response", "The usage endpoint may have changed", .warning)
    }
}

/// Codex log-scan reasons (CodexScanner's vocabulary).
public func codexScanFailureText(_ reason: String) -> (title: String, detail: String) {
    switch reason {
    case "no_sessions_dir": return ("Codex logs not found", "No sessions folder under ~/.codex; run Codex once")
    default:                return ("Codex log scan failed", "Check that ~/.codex/sessions is readable")
    }
}

/// Claude log-scan reasons (ClaudeScanner's vocabulary).
public func claudeScanFailureText(_ reason: String) -> (title: String, detail: String) {
    switch reason {
    case "no_projects_dir": return ("Claude logs not found", "No projects folder under the Claude home directory; run Claude Code once")
    // The scan still shows what it could read, so this is about incomplete totals.
    case "partial_read":    return ("Some Claude logs could not be read", "Cost estimates may be low; check that the projects folder in the Claude home directory is readable")
    default:                return ("Claude log scan failed", "Check that the projects folder in the Claude home directory is readable")
    }
}

// MARK: - Dropdown card

/// The Issues section: one callout per issue, worst first. nil when there are none,
/// so a healthy menu has no extra section. There is deliberately no collapsed
/// state: an issue the user can hide is an issue the user stops seeing.
public func issuesCard(_ issues: [Issue], now: Date) -> UsageCard? {
    guard !issues.isEmpty else { return nil }
    let blocks = issues.map { issue -> UsageCardBlock in
        var detail = issue.detail
        let ago = relativeAgo(issue.since, now: now)
        if ago != "just now" { detail = [detail, "since \(ago)"].compactMap { $0 }.joined(separator: " · ") }
        return .callout(UsageCallout(text: issue.title, detail: detail,
                                     severity: issue.severity == .error ? .critical : .warning))
    }
    return UsageCard(provider: nil, title: issues.count == 1 ? "1 issue" : "\(issues.count) issues",
                     badge: nil, freshness: nil, blocks: blocks)
}
