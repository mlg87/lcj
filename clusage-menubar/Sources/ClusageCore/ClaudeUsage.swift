/// ClaudeUsage.swift — pure parsing + aggregation for Claude Code session logs.
///
/// Claude Code writes one JSONL file per session under ~/.claude/projects/<project>/.
/// Each assistant message carries its billed usage:
///
///   {"type":"assistant","timestamp":"2026-12-01T10:00:00.123Z","requestId":"req_…",
///    "isSidechain":false,
///    "message":{"id":"msg_…","model":"claude-sonnet-4-5-20250929",
///      "usage":{"input_tokens":N,"output_tokens":N,
///               "cache_read_input_tokens":N,"cache_creation_input_tokens":N,
///               "cache_creation":{"ephemeral_5m_input_tokens":N,"ephemeral_1h_input_tokens":N}}}}
///
/// Verified on a real install: one message is written on several lines (one per
/// content block) that repeat the same usage, so lines are deduplicated by
/// message id + request id before anything is summed. Sidechain (subagent)
/// messages are billed too and are kept.
///
/// The windows, daily series and model rollup come from the same aggregation as
/// Codex (see `aggregateUsage`), so the Claude card reuses the Codex card's tiles,
/// chart and breakdown.

import Foundation

// MARK: - Model

/// Token usage of one Claude assistant message.
/// Codable so the app can persist parsed turns between launches.
public struct ClaudeTurn: Equatable, Sendable, Codable {
    public let timestamp: Date
    public let model: String?
    /// Uncached prompt tokens only: Claude reports cache reads separately,
    /// unlike Codex whose input includes them.
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let cacheWrite5mTokens: Int
    public let cacheWrite1hTokens: Int
    /// "<message id>|<request id>" (whichever exist); nil when the line has neither.
    public let key: String?

    public init(timestamp: Date, model: String?, inputTokens: Int, outputTokens: Int,
                cacheReadTokens: Int = 0, cacheWrite5mTokens: Int = 0, cacheWrite1hTokens: Int = 0,
                key: String? = nil) {
        self.timestamp = timestamp
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWrite5mTokens = cacheWrite5mTokens
        self.cacheWrite1hTokens = cacheWrite1hTokens
        self.key = key
    }

    /// Everything the model processed or produced. Cache reads count, as Codex's
    /// total counts its cached input, so the two cards' token figures compare.
    public var totalTokens: Int {
        inputTokens + outputTokens + cacheReadTokens + cacheWrite5mTokens + cacheWrite1hTokens
    }
}

/// Aggregated Claude usage: the same shape as Codex's. `sessionsToday` counts
/// sessions active today (see `claudeSessionKey`) and `limitStatus` is always nil.
public typealias ClaudeSummary = CodexSummary

// MARK: - Line parsing

/// Parse one JSONL line into a turn. nil for any line that is not an assistant
/// message with usage, or whose usage is all zero (synthetic placeholder messages).
public func parseClaudeLine(_ line: String) -> ClaudeTurn? {
    guard let data = line.data(using: .utf8),
          let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let message = doc["message"] as? [String: Any],
          let usage = message["usage"] as? [String: Any],
          let timestamp = parseCodexTimestamp(doc["timestamp"] as? String)
    else { return nil }

    func num(_ dict: [String: Any], _ key: String) -> Int {
        max(0, (dict[key] as? NSNumber)?.intValue ?? 0)
    }
    let input = num(usage, "input_tokens")
    let output = num(usage, "output_tokens")
    let cacheRead = num(usage, "cache_read_input_tokens")

    // The breakdown is authoritative; the flat total covers logs without one and
    // any part of the total the breakdown does not account for, at the 5-minute rate.
    var write5m = 0, write1h = 0
    if let split = usage["cache_creation"] as? [String: Any] {
        write5m = num(split, "ephemeral_5m_input_tokens")
        write1h = num(split, "ephemeral_1h_input_tokens")
    }
    let flat = num(usage, "cache_creation_input_tokens")
    if flat > write5m + write1h { write5m += flat - write5m - write1h }

    guard input + output + cacheRead + write5m + write1h > 0 else { return nil }

    let ids = [message["id"] as? String, doc["requestId"] as? String]
        .compactMap { $0 }.filter { !$0.isEmpty }
    let model = (message["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    return ClaudeTurn(timestamp: timestamp, model: model, inputTokens: input, outputTokens: output,
                      cacheReadTokens: cacheRead, cacheWrite5mTokens: write5m, cacheWrite1hTokens: write1h,
                      key: ids.isEmpty ? nil : ids.joined(separator: "|"))
}

/// Collapse repeated lines of one message into one turn, in order of first
/// appearance. A repeat can be written while the reply is still streaming, so the
/// copy with the most output tokens (the final count) is kept. Turns without a
/// key cannot be matched and are all kept.
public func dedupeClaudeTurns(_ turns: [ClaudeTurn]) -> [ClaudeTurn] {
    var result: [ClaudeTurn] = []
    var indexByKey: [String: Int] = [:]
    for turn in turns {
        guard let key = turn.key else { result.append(turn); continue }
        if let i = indexByKey[key] {
            if turn.outputTokens > result[i].outputTokens { result[i] = turn }
        } else {
            indexByKey[key] = result.count
            result.append(turn)
        }
    }
    return result
}

/// All turns in one log file's text, deduplicated.
public func parseClaudeLog(_ text: String) -> [ClaudeTurn] {
    dedupeClaudeTurns(text.split(separator: "\n", omittingEmptySubsequences: true)
        .compactMap { parseClaudeLine(String($0)) })
}

// MARK: - Cost

/// Estimated dollar cost of one turn, or nil when the model has no known price.
///
/// `requestCost` takes `input` as the whole prompt including cached tokens (the
/// Codex convention) but Claude's `input_tokens` excludes cache reads, so the
/// reads are added in. With the cache writes `requestCost` adds itself, the
/// above-N tier is judged on the same total Anthropic uses.
public func costOfClaudeTurn(_ t: ClaudeTurn, priceBook: PriceBook?) -> Double? {
    guard let p = priceBook?.price(forModel: t.model) else { return nil }
    return requestCost(p, input: t.inputTokens + t.cacheReadTokens, cachedInput: t.cacheReadTokens,
                       output: t.outputTokens, cacheWrite5m: t.cacheWrite5mTokens,
                       cacheWrite1h: t.cacheWrite1hTokens)
}

// MARK: - Aggregation

/// The session a log file belongs to. Subagents write their own files under
/// `<session>/subagents/`, next to the parent's `<session>.jsonl`.
public func claudeSessionKey(logPath: String) -> String {
    let directory = (logPath as NSString).deletingLastPathComponent as NSString
    guard directory.lastPathComponent == "subagents" else { return logPath }
    return directory.deletingLastPathComponent + ".jsonl"
}

/// Aggregate turns (grouped per log file) into today / 7-day / 30-day / month
/// totals with API-equivalent dollar estimates, exactly as Codex does.
///
/// A message that appears in more than one file (a resumed session can replay
/// history into a new file) is counted once: files are visited in path order and
/// the first copy wins. A turn whose model has no price adds tokens but no cost
/// and marks its windows as lower bounds. There is no built-in table and no default
/// rate: a model is matched by exact name or exact name plus a date suffix,
/// otherwise it has no price.
public func aggregateClaudeUsage(
    turnsBySession: [String: [ClaudeTurn]],
    priceBook: PriceBook? = nil,
    now: Date = Date(),
    calendar: Calendar = .current
) -> ClaudeSummary {
    var seen = Set<String>()
    var unique: [String: [ClaudeTurn]] = [:]
    for path in turnsBySession.keys.sorted() {
        let turns = (turnsBySession[path] ?? []).filter { turn in
            guard let key = turn.key else { return true }
            return seen.insert(key).inserted
        }
        if !turns.isEmpty { unique[claudeSessionKey(logPath: path), default: []] += turns }
    }
    return aggregateUsage(
        eventsBySession: unique,
        timestamp: { $0.timestamp },
        measure: { t in
            UsageMeasure(totalTokens: t.totalTokens, outputTokens: t.outputTokens, model: t.model,
                         cost: costOfClaudeTurn(t, priceBook: priceBook))
        },
        limitStatus: nil, pricesAvailable: priceBook != nil, now: now, calendar: calendar)
}
