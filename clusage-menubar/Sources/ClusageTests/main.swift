/// ClusageTests/main.swift — assertion-based test runner.
///
/// WHY not XCTest/swift-testing: both require the full Xcode toolchain; CLT-only
/// Swift installations don't provide `import XCTest` or `import Testing`. A plain
/// executable target that exit(1)s on failure integrates cleanly with `make test`
/// and CI without any framework dependency.

import ClusageCore
import Foundation

// MARK: - Test harness

// nonisolated(unsafe): top-level vars in main.swift are @MainActor in Swift 6;
// test helpers are nonisolated. Safe here — test runner is single-threaded.
nonisolated(unsafe) var failures = 0

func expect(_ cond: Bool, _ msg: String, file: String = #file, line: Int = #line) {
    if !cond {
        failures += 1
        print("FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]: \(msg)")
    }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String, file: String = #file, line: Int = #line) {
    if a != b {
        failures += 1
        print("FAIL [\(URL(fileURLWithPath: file).lastPathComponent):\(line)]: \(msg) — got \(a), expected \(b)")
    }
}

// MARK: - Fixtures

/// Full live API response captured 2026-07-10 from the claude.ai org-usage endpoint
/// (GET /api/organizations/{orgId}/usage). Response shape matches the previous internal
/// endpoint — UsageSnapshot.parse works unchanged (verified against ClaudeUsageBar's
/// parser, 2026-07-10). This fixture pins the real shape so parse changes break visibly.
let fullLiveFixture = """
{
  "five_hour": {"utilization": 9.0, "resets_at": "2026-07-11T02:00:00.156578+00:00"},
  "seven_day": {"utilization": 12.0, "resets_at": "2026-07-14T19:00:00.156597+00:00"},
  "seven_day_opus": null,
  "limits": [
    {"kind": "session",       "group": "session", "percent": 9,  "severity": "normal", "resets_at": "2026-07-11T02:00:00.156578+00:00", "scope": null, "is_active": false},
    {"kind": "weekly_all",    "group": "weekly",  "percent": 12, "severity": "normal", "resets_at": "2026-07-14T19:00:00.156597+00:00", "scope": null, "is_active": true},
    {"kind": "weekly_scoped", "group": "weekly",  "percent": 5,  "severity": "normal", "resets_at": "2026-07-14T19:00:00.156863+00:00", "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}, "is_active": false}
  ]
}
"""

/// Fixture without `limits` but with five_hour / seven_day (fallback path).
let fallbackFixture = """
{
  "five_hour": {"utilization": 42.0, "resets_at": "2026-07-11T02:00:00+00:00"},
  "seven_day": {"utilization": 78.0, "resets_at": "2026-07-14T19:00:00+00:00"}
}
"""


/// Usage-based (API-billed) enterprise org, captured 2026-11-30: every plan bucket is
/// null and `limits` is empty; the monthly budget lives only in `spend`.
let usageBasedFixture = """
{
  "five_hour": null, "seven_day": null, "seven_day_opus": null, "seven_day_sonnet": null,
  "extra_usage": {"is_enabled": true, "monthly_limit": 100000, "used_credits": 610.0, "utilization": 0.61, "currency": "USD"},
  "limits": [],
  "spend": {
    "used":  {"amount_minor": 610,    "currency": "USD", "exponent": 2},
    "limit": {"amount_minor": 100000, "currency": "USD", "exponent": 2},
    "percent": 1, "severity": "normal", "enabled": true, "disabled_reason": null
  }
}
"""

/// Weekly-only plan (claude.ai `Ultra`, tier `default_claude_max_20x`), captured 2026-12-04:
/// no `session` limit, `five_hour` null.
let weeklyOnlyFixture = """
{
  "five_hour": null,
  "seven_day": {"utilization": 32, "utilization_precise": 31.7, "resets_at": "2026-12-08T19:00:00.066063+00:00"},
  "limits": [
    {"kind": "weekly_all", "group": "weekly", "percent": 32, "severity": "normal",
     "resets_at": "2026-12-08T19:00:00.066063+00:00", "scope": null, "is_active": true, "percent_precise": 31.7},
    {"kind": "weekly_scoped", "group": "weekly", "percent": 1, "severity": "normal",
     "resets_at": "2026-12-08T19:00:00.066256+00:00",
     "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}, "is_active": false, "percent_precise": 0.2}
  ],
  "spend": {"used": {"amount_minor": 0, "currency": "USD", "exponent": 2}, "limit": null, "percent": 0,
            "severity": "normal", "enabled": false, "disabled_reason": null},
  "seven_day_breakdown": {
    "as_of": "2026-12-04T15:58:58.080036+00:00",
    "window_started_at": "2026-12-01T19:00:00.066063+00:00",
    "rows": [
      {"key": "claude_code", "display_name": "Claude Code", "percent": 100, "percent_of_limit": 32},
      {"key": "chat", "display_name": "Chats", "percent": 0, "percent_of_limit": 0},
      {"key": "cowork", "display_name": "Cowork", "percent": 0, "percent_of_limit": 0},
      {"key": "other", "display_name": "Other", "percent": 0, "percent_of_limit": 0}
    ]
  }
}
"""

// MARK: - Tests: UsageSnapshot.parse

func testFullLiveFixture() {
    let data = fullLiveFixture.data(using: .utf8)!
    let snap = UsageSnapshot.parse(data)
    expect(snap != nil, "Full live fixture: parse returned nil")
    guard let snap else { return }

    // session
    expect(snap.session != nil, "Full fixture: session should be non-nil")
    expectEqual(snap.session?.percent, 9, "Full fixture: session percent")
    expectEqual(snap.session?.label, "5H", "Full fixture: session label")
    expect(snap.session?.resetsAt != nil, "Full fixture: session resetsAt non-nil")

    // weeklyScoped
    expect(snap.weeklyScoped != nil, "Full fixture: weeklyScoped should be non-nil")
    expectEqual(snap.weeklyScoped?.percent, 5, "Full fixture: weeklyScoped percent")
    expectEqual(snap.weeklyScoped?.label, "FABLE", "Full fixture: weeklyScoped label (uppercased)")
    expect(snap.weeklyScoped?.resetsAt != nil, "Full fixture: weeklyScoped resetsAt non-nil")

    // weeklyAll
    expect(snap.weeklyAll != nil, "Full fixture: weeklyAll should be non-nil")
    expectEqual(snap.weeklyAll?.percent, 12, "Full fixture: weeklyAll percent")
    expectEqual(snap.weeklyAll?.label, "WEEK", "Full fixture: weeklyAll label")
    expect(snap.weeklyAll?.resetsAt != nil, "Full fixture: weeklyAll resetsAt non-nil")
}

func testParseResetDate() {
    // The 6-digit fractional-second string from the live fixture.
    let iso = "2026-07-11T02:00:00.156578+00:00"
    let date = parseResetDate(iso)
    expect(date != nil, "parseResetDate: returned nil for live fixture string")
    // Verify epoch — 2026-07-11T02:00:00Z = 1783735200
    // (= 2026-01-01 1767225600 + 191*86400 + 7200; 1752199200 is 2025-07-11, one year early)
    if let d = date {
        let expected = Date(timeIntervalSince1970: 1783735200)
        expect(abs(d.timeIntervalSince(expected)) < 1, "parseResetDate: epoch mismatch — got \(d.timeIntervalSince1970), expected 1783735200")
    }
}

func testFallbackFixture() {
    let data = fallbackFixture.data(using: .utf8)!
    let snap = UsageSnapshot.parse(data)
    expect(snap != nil, "Fallback fixture: parse returned nil")
    guard let snap else { return }
    expectEqual(snap.session?.percent, 42, "Fallback: session percent")
    expectEqual(snap.weeklyAll?.percent, 78, "Fallback: weeklyAll percent")
    expect(snap.weeklyScoped == nil, "Fallback: weeklyScoped should be nil")
}

func testBadShapeFixtures() {
    // Empty object — no five_hour, no limits
    let empty = "{}".data(using: .utf8)!
    expect(UsageSnapshot.parse(empty) == nil, "bad_shape: empty object should return nil")

    // Non-JSON garbage
    let garbage = "not json".data(using: .utf8)!
    expect(UsageSnapshot.parse(garbage) == nil, "bad_shape: garbage should return nil")

    // limits[] present but empty (and no fallback fields) → nil
    let emptyLimits = #"{"limits":[]}"#.data(using: .utf8)!
    expect(UsageSnapshot.parse(emptyLimits) == nil, "bad_shape: empty limits with no fallback → nil")
}

func testPercentClamping() {
    let fixture = #"""
    {"limits":[
      {"kind":"session","percent":250,"resets_at":null},
      {"kind":"weekly_all","percent":-5,"resets_at":null}
    ]}
    """#.data(using: .utf8)!
    let snap = UsageSnapshot.parse(fixture)
    expect(snap != nil, "Clamping: parse returned nil")
    expectEqual(snap?.session?.percent, 100, "Clamping: 250 should clamp to 100")
    expectEqual(snap?.weeklyAll?.percent, 0, "Clamping: -5 should clamp to 0")

    // Fractional percent (9.6 → 10)
    let fracFixture = #"""
    {"limits":[{"kind":"session","percent":9.6,"resets_at":null},{"kind":"weekly_all","percent":12,"resets_at":null}]}
    """#.data(using: .utf8)!
    let fracSnap = UsageSnapshot.parse(fracFixture)
    expectEqual(fracSnap?.session?.percent, 10, "Clamping: 9.6 should round to 10")
}

// MARK: - Tests: CookieAuth

func testSanitizeCookie() {
    // Passthrough — no label, no whitespace
    expectEqual(sanitizeCookie("a=1; b=2"), "a=1; b=2", "sanitizeCookie: passthrough")

    // Trim leading/trailing whitespace and newlines
    expectEqual(sanitizeCookie("  a=1\n"), "a=1", "sanitizeCookie: trims whitespace")

    // Strip "Cookie:" header label (with space) — case-insensitive
    expectEqual(sanitizeCookie("Cookie: a=1"), "a=1", "sanitizeCookie: strips 'Cookie: ' label")
    expectEqual(sanitizeCookie("cookie:a=1"), "a=1", "sanitizeCookie: strips 'cookie:' label case-insensitively")
}

func testOrgIdFromCookie() {
    // Mid-string with spaces after semicolons
    expectEqual(
        orgId(fromCookie: "anthropic-device-id=x; lastActiveOrg=1234-abcd; sessionKey=sk-ant"),
        "1234-abcd",
        "orgId: mid-string extraction"
    )

    // Absent key → nil
    expect(
        orgId(fromCookie: "sessionKey=sk-ant") == nil,
        "orgId: absent key should return nil"
    )

    // Empty value → nil
    expect(
        orgId(fromCookie: "lastActiveOrg=; sessionKey=x") == nil,
        "orgId: empty value should return nil"
    )
}

// MARK: - Tests: menuBarTime

func testMenuBarTime() {
    // nil → "–:–"
    expectEqual(menuBarTime(nil), "–:–", "menuBarTime(nil)")

    // Fixed date: 2026-07-13T01:00:00Z = 1783728000
    // In America/New_York (UTC-4 in July) that's 2026-07-12 21:00 local (9:00 PM)
    let date = Date(timeIntervalSince1970: 1783728000)
    let nyTZ = TimeZone(identifier: "America/New_York")!

    let en_US = Locale(identifier: "en_US")
    let usResult = menuBarTime(date, locale: en_US, timeZone: nyTZ)
    expect(usResult.contains("PM") || usResult.contains("pm"),
           "menuBarTime: en_US should produce 12h format containing PM, got: \(usResult)")

    let en_GB = Locale(identifier: "en_GB")
    let gbResult = menuBarTime(date, locale: en_GB, timeZone: nyTZ)
    expect(!gbResult.contains("AM") && !gbResult.contains("PM") && !gbResult.contains("am") && !gbResult.contains("pm"),
           "menuBarTime: en_GB should produce 24h format without AM/PM, got: \(gbResult)")
}

// MARK: - Tests: band

func testBand() {
    expectEqual(band(forPercent: 0),   .ok,       "band(0)=ok")
    expectEqual(band(forPercent: 69),  .ok,       "band(69)=ok")
    expectEqual(band(forPercent: 70),  .warn,     "band(70)=warn")
    expectEqual(band(forPercent: 89),  .warn,     "band(89)=warn")
    expectEqual(band(forPercent: 90),  .critical, "band(90)=critical")
    expectEqual(band(forPercent: 100), .critical, "band(100)=critical")
}

// MARK: - Tests: menuBarShortLabel

func testMenuBarShortLabel() {
    expectEqual(menuBarShortLabel("5H"), "5H", "5H stays 5H")
    expectEqual(menuBarShortLabel("WEEK"), "WK", "WEEK abbreviates to WK")
    expectEqual(menuBarShortLabel("FABLE"), "F",  "FABLE maps to F")
    expectEqual(menuBarShortLabel("op"), "OP", "short labels are uppercased")
    expectEqual(menuBarShortLabel("  "), "–", "blank label falls back to dash")
}

// MARK: - Tests: RefreshInterval

func testRefreshIntervalNormalize() {
    for m in RefreshInterval.allowedMinutes {
        expectEqual(RefreshInterval.normalize(m), m, "allowed value \(m) passes through")
    }
    expectEqual(RefreshInterval.normalize(0), 5, "absent (0) falls back to default")
    expectEqual(RefreshInterval.normalize(4), 5, "disallowed value falls back to default")
    expectEqual(RefreshInterval.normalize(-1), 5, "negative falls back to default")
    expectEqual(RefreshInterval.defaultMinutes, 5, "default stays the historical 5-min cadence")
}

// MARK: - Tests: Codex session-log parsing

/// Real `token_count` line captured 2026-08-26 from ~/.codex/sessions.
let codexTokenCountLine = """
{"timestamp":"2026-08-26T19:34:25.107Z","ordinal":23,"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":65477,"cached_input_tokens":46592,"cache_write_input_tokens":0,"output_tokens":317,"reasoning_output_tokens":64,"total_tokens":65794},"last_token_usage":{"input_tokens":33183,"cached_input_tokens":31488,"cache_write_input_tokens":0,"output_tokens":118,"reasoning_output_tokens":18,"total_tokens":33301},"model_context_window":258400},"rate_limits":{"limit_id":"codex","primary":null,"secondary":null}}}
"""

func testParseCodexTokenCountLine() {
    guard let turn = parseCodexTokenCountLine(codexTokenCountLine) else {
        expect(false, "codex: real token_count line should parse")
        return
    }
    expectEqual(turn.inputTokens, 33183, "codex: input from last_token_usage (per-turn delta, not cumulative)")
    expectEqual(turn.cachedInputTokens, 31488, "codex: cached input")
    expectEqual(turn.outputTokens, 118, "codex: output")
    expectEqual(turn.totalTokens, 33301, "codex: total")
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    expectEqual(utc.component(.hour, from: turn.timestamp), 19, "codex: timestamp parsed with fractional seconds")

    expect(parseCodexTokenCountLine("{\"type\":\"session_meta\",\"payload\":{}}") == nil,
           "codex: non-token_count line returns nil")
    expect(parseCodexTokenCountLine("{not json") == nil, "codex: malformed JSON returns nil")
    expect(parseCodexTokenCountLine(
        "{\"timestamp\":\"2026-08-26T19:34:25.107Z\",\"payload\":{\"type\":\"token_count\",\"info\":null}}") == nil,
           "codex: token_count with null info returns nil")

    let noFraction = """
    {"timestamp":"2026-08-26T19:34:25Z","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5,"total_tokens":15}}}}
    """
    expectEqual(parseCodexTokenCountLine(noFraction)?.totalTokens, 15,
                "codex: timestamp without fractional seconds still parses")
}

func testParseCodexModelAndLimitLines() {
    let turnContextLine = """
    {"timestamp":"2026-08-26T19:50:02.480Z","type":"turn_context","payload":{"turn_id":"x","cwd":"/tmp","model":"gpt-5.6-luna","approval_policy":"never"}}
    """
    expectEqual(parseCodexModelLine(turnContextLine), "gpt-5.6-luna", "codex: model from turn_context")
    expect(parseCodexModelLine(codexTokenCountLine) == nil, "codex: token_count line yields no model")

    let sessionMetaLine = """
    {"timestamp":"2026-08-26T09:26:33.000Z","type":"session_meta","payload":{"session_id":"x","base_instructions":{"text":"...","provenance":{"model":"gpt-5.6-luna"}}}}
    """
    expectEqual(parseCodexModelLine(sessionMetaLine), "gpt-5.6-luna",
                "codex: model from session_meta base_instructions.provenance (ambient sessions)")

    let healthy = """
    {"timestamp":"2026-08-26T19:34:25.107Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":1}},"rate_limits":{"limit_id":"codex","primary":null,"secondary":null,"credits":{"has_credits":true,"unlimited":false,"balance":null},"spend_control_reached":null,"plan_type":"business","rate_limit_reached_type":null}}}
    """
    if let limit = parseCodexLimitStatus(healthy) {
        expectEqual(limit.planType, "business", "codex: plan type parsed")
        expectEqual(limit.hasCredits, true, "codex: has_credits parsed")
        expect(limit.creditBalance == nil, "codex: null balance stays nil")
        expect(!limit.isLimited, "codex: healthy status is not limited")
    } else {
        expect(false, "codex: limit status parses from real-shaped rate_limits")
    }

    let limited = """
    {"timestamp":"2026-08-26T19:34:25.107Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"credits":{"has_credits":false},"spend_control_reached":true,"rate_limit_reached_type":"credits_exhausted","primary":{"used_percent":97.6,"reset_at":1788220801},"secondary":{"used_percent":43.2,"reset_at":1788307201}}}}
    """
    if let status = parseCodexLimitStatus(limited) {
        expect(status.isLimited, "codex: spend control / exhausted credits flag as limited")
        expectEqual(status.primaryUsedPercent, 98, "codex: primary used_percent rounded")
        expectEqual(status.primaryResetsAt, Date(timeIntervalSince1970: 1788220801),
                    "codex: primary reset parsed")
        expectEqual(status.secondaryUsedPercent, 43, "codex: secondary used_percent rounded")
        expectEqual(status.secondaryResetsAt, Date(timeIntervalSince1970: 1788307201),
                    "codex: secondary reset parsed")
    } else {
        expect(false, "codex: limited status parses")
    }

    let cliSpelling = """
    {"timestamp":"2026-08-26T19:34:25.107Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":12.0,"window_minutes":300,"resets_at":1788220801}}}}
    """
    expectEqual(parseCodexLimitStatus(cliSpelling)?.primaryResetsAt, Date(timeIntervalSince1970: 1788220801),
                "codex: resets_at (CLI spelling) parses like reset_at")
}

// MARK: - Tests: Codex aggregation + pricing

/// Fixed clock for the window tests: 2026-08-26 14:00 in America/Denver.
func codexTestCalendar() -> (cal: Calendar, now: Date) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let now = cal.date(from: DateComponents(year: 2026, month: 8, day: 26, hour: 14))!
    return (cal, now)
}

func testAggregateCodexUsage() {
    let (cal, now) = codexTestCalendar()
    func turn(daysAgo: Int, hour: Int, total: Int, output: Int) -> CodexTurn {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        let ts = cal.date(byAdding: .hour, value: hour, to: day)!
        return CodexTurn(timestamp: ts, inputTokens: total - output, cachedInputTokens: 0,
                         outputTokens: output, totalTokens: total)
    }

    let sessions: [String: [CodexTurn]] = [
        "a.jsonl": [turn(daysAgo: 0, hour: 9, total: 1000, output: 100),
                    turn(daysAgo: 0, hour: 10, total: 2000, output: 200)],
        "b.jsonl": [turn(daysAgo: 3, hour: 12, total: 5000, output: 500)],
        "c.jsonl": [turn(daysAgo: 6, hour: 8, total: 700, output: 70)],    // oldest in-7d-window day
        "d.jsonl": [turn(daysAgo: 7, hour: 8, total: 9999, output: 999)],  // outside 7d, inside 30d
        "e.jsonl": [turn(daysAgo: 27, hour: 8, total: 111, output: 11)],   // Jul 30: inside 30d, before month start
        "f.jsonl": [turn(daysAgo: 40, hour: 8, total: 5555, output: 55)],  // outside every window
    ]

    let summary = aggregateCodexUsage(turnsBySession: sessions, now: now, calendar: cal)
    expectEqual(summary.todayTotal, 3000, "codex agg: today sums both turns of session a")
    expectEqual(summary.todayOutput, 300, "codex agg: today output")
    expectEqual(summary.last7DaysTotal, 8700, "codex agg: 7-day window includes day-6, excludes day-7")
    expectEqual(summary.last7DaysOutput, 870, "codex agg: 7-day output")
    expectEqual(summary.last30DaysTotal, 18810, "codex agg: 30-day window adds day-7 and day-27, excludes day-40")
    // now = Aug 26 → month starts Aug 1: excludes day-27 (Jul 30) but includes day-7 (Aug 19).
    expectEqual(summary.monthToDateTotal, 18699, "codex agg: month-to-date starts at calendar month start")
    expectEqual(summary.sessionsToday, 1, "codex agg: only session a active today")
    expectEqual(summary.lastActivity, sessions["a.jsonl"]![1].timestamp, "codex agg: lastActivity is newest turn")

    let empty = aggregateCodexUsage(turnsBySession: [:], now: now, calendar: cal)
    expectEqual(empty.todayTotal, 0, "codex agg: empty input → zero totals")
    expect(empty.lastActivity == nil, "codex agg: empty input → nil lastActivity")
}

/// Small hand-written stand-in for LiteLLM's model_prices_and_context_window.json.
/// It carries the shapes the filter must keep (standard rates, `_above_<N>k_tokens`
/// tiers, the 1-hour cache-write rate) and the ones it must drop (other providers,
/// slash-prefixed hosted copies, non-chat modes, batch/flex/priority variants).
let litellmFixture = """
{
  "sample_spec": {"max_tokens": "LEGACY", "input_cost_per_token": 0.0},
  "gpt-5.6-luna": {"litellm_provider": "openai", "mode": "chat",
    "input_cost_per_token": 2e-7, "output_cost_per_token": 1.2e-6, "cache_read_input_token_cost": 2e-8,
    "input_cost_per_token_batches": 1e-7, "output_cost_per_token_batches": 6e-7},
  "gpt-5.6-sol": {"litellm_provider": "openai", "mode": "responses",
    "input_cost_per_token": 5e-6, "output_cost_per_token": 3e-5, "cache_read_input_token_cost": 5e-7,
    "input_cost_per_token_above_272k_tokens": 1e-5, "output_cost_per_token_above_272k_tokens": 4.5e-5,
    "cache_read_input_token_cost_above_272k_tokens": 1e-6,
    "input_cost_per_token_priority": 1e-5, "output_cost_per_token_flex": 1.5e-5,
    "input_cost_per_token_above_272k_tokens_priority": 2e-5},
  "gpt-5.4": {"litellm_provider": "openai", "mode": "chat",
    "input_cost_per_token": 2.5e-6, "output_cost_per_token": 1.5e-5, "cache_read_input_token_cost": 2.5e-7},
  "gpt-5.4-mini": {"litellm_provider": "openai", "mode": "chat",
    "input_cost_per_token": 7.5e-7, "output_cost_per_token": 4.5e-6, "cache_read_input_token_cost": 7.5e-8},
  "claude-sonnet-x": {"litellm_provider": "anthropic", "mode": "chat",
    "input_cost_per_token": 3e-6, "output_cost_per_token": 1.5e-5, "cache_read_input_token_cost": 3e-7,
    "cache_creation_input_token_cost": 3.75e-6, "cache_creation_input_token_cost_above_1hr": 6e-6,
    "input_cost_per_token_above_200k_tokens": 6e-6, "output_cost_per_token_above_200k_tokens": 2.25e-5,
    "cache_creation_input_token_cost_above_1hr_above_200k_tokens": 1.2e-5,
    "cache_creation_input_token_cost_above_12hr": 9e-6, "input_cost_per_token_ultrafast": 1e-5,
    "input_cost_per_token_decisions": 1e-5},
  "azure/gpt-5.6-luna": {"litellm_provider": "openai", "mode": "chat",
    "input_cost_per_token": 9e-7, "output_cost_per_token": 9e-6},
  "gpt-image-1": {"litellm_provider": "openai", "mode": "image_generation",
    "input_cost_per_token": 5e-6, "output_cost_per_token": 4e-5},
  "gemini-2.5-pro": {"litellm_provider": "gemini", "mode": "chat",
    "input_cost_per_token": 1e-6, "output_cost_per_token": 1e-5},
  "gpt-no-output": {"litellm_provider": "openai", "mode": "chat", "input_cost_per_token": 1e-6}
}
"""

let priceFixtureDate = Date(timeIntervalSince1970: 1_790_000_000)

func fixturePriceBook() -> PriceBook {
    PriceBook.filter(litellmJSON: Data(litellmFixture.utf8), fetchedAt: priceFixtureDate, etag: "\"abc\"")!
}

func testPriceBookFilter() {
    let book = fixturePriceBook()
    expectEqual(Set(book.models.keys),
                ["gpt-5.6-luna", "gpt-5.6-sol", "gpt-5.4", "gpt-5.4-mini", "claude-sonnet-x"],
                "price filter: only openai/anthropic bare-key chat/responses models with input+output rates")
    expectEqual(book.etag, "\"abc\"", "price filter: etag carried through")
    expectEqual(book.fetchedAt, priceFixtureDate, "price filter: fetchedAt carried through")

    let luna = book.models["gpt-5.6-luna"]!
    expectEqual(luna.input, 2e-7, "price filter: input rate")
    expectEqual(luna.output, 1.2e-6, "price filter: output rate")
    expectEqual(luna.cacheRead, 2e-8, "price filter: cache read rate")
    expect(luna.cacheWrite5m == nil && luna.cacheWrite1h == nil, "price filter: absent cache-write rates stay nil")
    expect(luna.tiers.isEmpty, "price filter: batch variants are not tiers")

    let sol = book.models["gpt-5.6-sol"]!
    expectEqual(sol.tiers.count, 1, "price filter: one tier for the 272k variants; priority variants dropped")
    expectEqual(sol.tiers.first?.aboveTokens, 272_000, "price filter: _above_272k_tokens → 272,000")
    expectEqual(sol.tiers.first?.input, 1e-5, "price filter: tier input rate")
    expectEqual(sol.tiers.first?.output, 4.5e-5, "price filter: tier output rate")
    expectEqual(sol.tiers.first?.cacheRead, 1e-6, "price filter: tier cache read rate")

    let claude = book.models["claude-sonnet-x"]!
    expectEqual(claude.cacheWrite5m, 3.75e-6, "price filter: 5-minute cache-write rate")
    expectEqual(claude.cacheWrite1h, 6e-6, "price filter: _above_1hr is the 1-hour cache-write rate")
    expectEqual(claude.tiers.count, 1, "price filter: _above_12hr, ultrafast, decisions are dropped")
    expectEqual(claude.tiers.first?.cacheWrite1h, 1.2e-5, "price filter: _above_1hr_above_200k is the tier 1-hour write rate")
    expectEqual(claude.tiers.first?.aboveTokens, 200_000, "price filter: 200k tier threshold")
    expect(claude.tiers.first?.cacheWrite5m == nil, "price filter: a tier keeps only the rates the file gives it")

    // Fail closed: nothing usable must never become a cache.
    func filtered(_ s: String) -> PriceBook? {
        PriceBook.filter(litellmJSON: Data(s.utf8), fetchedAt: priceFixtureDate, etag: nil)
    }
    expect(filtered("") == nil, "price filter: empty body → nil")
    expect(filtered("not json") == nil, "price filter: malformed → nil")
    expect(filtered(String(litellmFixture.dropLast(40))) == nil, "price filter: truncated file → nil")
    expect(filtered("[1,2,3]") == nil, "price filter: non-object root → nil")
    expect(filtered("{}") == nil, "price filter: empty object → nil")
    expect(filtered("{\"gemini\": {\"litellm_provider\": \"gemini\", \"mode\": \"chat\", \"input_cost_per_token\": 1, \"output_cost_per_token\": 1}}") == nil,
           "price filter: zero qualifying entries → nil")
}

func testPriceBookCodableAndFreshness() {
    let book = fixturePriceBook()
    let data = try! JSONEncoder().encode(book)
    expectEqual(try? JSONDecoder().decode(PriceBook.self, from: data), book, "price book: Codable round trip")
    expect((try? JSONDecoder().decode(PriceBook.self, from: Data("{\"models\": 3}".utf8))) == nil,
           "price book: an older or corrupt cache shape fails to decode")

    let t = priceFixtureDate
    expect(book.isFresh(now: t.addingTimeInterval(23 * 3600)), "price book: under 24h is fresh")
    expect(!book.isFresh(now: t.addingTimeInterval(25 * 3600)), "price book: over 24h is stale")
    expect(book.isFresh(now: t.addingTimeInterval(-3600)), "price book: a fetchedAt in the future counts as fresh, not stale")
    expect(!book.isFresh(now: t.addingTimeInterval(PriceBook.maxAge)), "price book: exactly 24h old is stale")
    expect(book.isFresh(now: t.addingTimeInterval(PriceBook.maxAge - 1)), "price book: 1s under 24h is fresh")

    let later = t.addingTimeInterval(30 * 3600)
    let touched = book.touched(at: later)
    expectEqual(touched.etag, book.etag, "touched: etag kept")
    expectEqual(touched.models, book.models, "touched: models kept")
    expect(touched.isFresh(now: later), "touched: stamped as fresh at the new time")
}

func testPriceBookRateRejection() {
    func book(_ fields: String) -> PriceBook? {
        let json = "{\"m\": {\"litellm_provider\": \"openai\", \"mode\": \"chat\", \(fields)}}"
        return PriceBook.filter(litellmJSON: Data(json.utf8), fetchedAt: priceFixtureDate, etag: nil)
    }
    expect(book("\"input_cost_per_token\": 1e-6, \"output_cost_per_token\": 2e-6") != nil, "rate: valid entry is kept")
    expect(book("\"input_cost_per_token\": -1e-6, \"output_cost_per_token\": 2e-6") == nil, "rate: negative input rate drops the model")
    expect(book("\"input_cost_per_token\": \"1e-6\", \"output_cost_per_token\": 2e-6") == nil, "rate: string rate drops the model")
    expect(book("\"input_cost_per_token\": true, \"output_cost_per_token\": 2e-6") == nil,
           "rate: JSON true is not a rate of 1 dollar per token")
    expect(book("\"input_cost_per_token\": 1e-6, \"output_cost_per_token\": false") == nil, "rate: JSON false is not a rate")
    let kept = book("\"input_cost_per_token\": 1e-6, \"output_cost_per_token\": 2e-6, \"cache_read_input_token_cost\": -3e-7")
    expect(kept != nil && kept?.models["m"]?.cacheRead == nil, "rate: a negative cache-read rate is nil, the model is kept")
    expectEqual(kept?.models["m"]?.input, 1e-6, "rate: the other rates survive")
}

func testPriceBookDateSuffixMatching() {
    let m = ModelPrice(input: 1e-6, output: 2e-6)
    let book = PriceBook(fetchedAt: priceFixtureDate, etag: nil,
                         models: ["gpt-5": m, "claude-opus-4": ModelPrice(input: 5e-6, output: 2.5e-5)])
    expectEqual(book.price(forModel: "gpt-5"), m, "match: exact key")
    expect(book.price(forModel: "gpt-5.9-foo") == nil, "match: an unlisted sibling does not resolve to a shorter key")
    expect(book.price(forModel: "gpt-5-mini") == nil, "match: a non-date suffix does not match")
    expect(book.price(forModel: "claude-opus-4-5") == nil, "match: claude-opus-4-5 is not claude-opus-4")
    expectEqual(book.price(forModel: "gpt-5-2026-08-01"), m, "match: -YYYY-MM-DD suffix")
    expectEqual(book.price(forModel: "claude-opus-4-20260801")?.input, 5e-6, "match: -YYYYMMDD suffix")
    expect(book.price(forModel: "gpt-5-2026-08") == nil, "match: partial date does not match")
    expect(book.price(forModel: "gpt-5-2026-08-01x") == nil, "match: trailing text after the date does not match")
    expect(book.price(forModel: "gpt-5-2026080") == nil, "match: 7-digit suffix does not match")
    expect(book.price(forModel: "gpt-5@20260801") == nil, "match: @ suffix is not accepted")
    expect(book.price(forModel: "gpt-5-mini-2026-08-01") == nil, "match: a dated unlisted model does not resolve to a shorter key")
    expect(book.price(forModel: "-20260801") == nil, "match: a bare date suffix matches nothing")
}

func testRequestCostPicksHighestTier() {
    let price = ModelPrice(input: 1e-6, output: 0, tiers: [
        PriceTier(aboveTokens: 200_000, input: 2e-6),
        PriceTier(aboveTokens: 500_000, input: 4e-6),
    ])
    func cost(_ input: Int) -> Double {
        requestCost(price, input: input, cachedInput: 0, output: 0, cacheWrite5m: 0, cacheWrite1h: 0)
    }
    expect(abs(cost(100_000) - 0.1) < 1e-9, "tiers: under both thresholds uses the base rate")
    expect(abs(cost(300_000) - 0.6) < 1e-9, "tiers: past the first threshold uses the first tier")
    expect(abs(cost(600_000) - 2.4) < 1e-9, "tiers: past both thresholds uses the highest passed one")
}

func testCodexPricing() {
    let (cal, now) = codexTestCalendar()
    let book = fixturePriceBook()

    // Resolution contract: exact key, then longest key plus a date suffix, otherwise
    // nil. There is no default rate; it would silently mis-price a model nobody has priced.
    expectEqual(book.price(forModel: "gpt-5.6-luna"), book.models["gpt-5.6-luna"], "pricing: exact hit")
    expectEqual(book.price(forModel: "gpt-5.6-luna-2026-09-01"), book.models["gpt-5.6-luna"],
                "pricing: key plus a date suffix")
    expect(book.price(forModel: "codex-auto-review") == nil, "pricing: unknown model → nil")
    expect(book.price(forModel: nil) == nil, "pricing: nil model → nil")
    expect(book.price(forModel: "") == nil, "pricing: empty model → nil")
    // "gpt-5.4-mini-…" prefixes both "gpt-5.4-mini" and "gpt-5.4"; Dictionary
    // order is randomized per process, so only longest-match-wins is stable.
    expectEqual(book.price(forModel: "gpt-5.4-mini-2026-08-01"), book.models["gpt-5.4-mini"],
                "pricing: ambiguous prefix resolves to the longest match")
    expectEqual(book.price(forModel: "gpt-5.4-2026-08-01"), book.models["gpt-5.4"],
                "pricing: shorter prefix still resolves when it is the longest match")

    // requestCost: input includes the cached portion.
    let luna = book.models["gpt-5.6-luna"]!
    expect(abs(requestCost(luna, input: 2_000_000, cachedInput: 1_000_000, output: 1_000_000,
                           cacheWrite5m: 0, cacheWrite1h: 0) - 1.42) < 1e-9,
           "request cost: luna uncached/cached/output split")
    let sol = book.models["gpt-5.6-sol"]!
    expect(abs(requestCost(sol, input: 200_000, cachedInput: 0, output: 100_000,
                           cacheWrite5m: 0, cacheWrite1h: 0) - 4.0) < 1e-9,
           "request cost: sol base rates (0.2M×$5 + 0.1M×$30)")
    // Exactly at the threshold is not above it; one token past reprices the whole request.
    expect(abs(requestCost(sol, input: 272_000, cachedInput: 0, output: 0,
                           cacheWrite5m: 0, cacheWrite1h: 0) - 1.36) < 1e-9,
           "request cost: input equal to the tier threshold stays at the base rate")
    expect(abs(requestCost(sol, input: 300_000, cachedInput: 100_000, output: 10_000,
                           cacheWrite5m: 0, cacheWrite1h: 0) - (200_000 * 1e-5 + 100_000 * 1e-6 + 10_000 * 4.5e-5)) < 1e-9,
           "request cost: above the threshold the tier rates replace the base rates")
    // A model with no cache-read rate bills cached tokens as ordinary input.
    let claude = book.models["claude-sonnet-x"]!
    expect(abs(requestCost(claude, input: 1_000, cachedInput: 0, output: 1_000,
                           cacheWrite5m: 50_000, cacheWrite1h: 50_000) - (0.003 + 0.015 + 0.1875 + 0.3)) < 1e-9,
           "request cost: 5-minute and 1-hour cache writes use their own rates")
    // Tier lacks cacheWrite rates → the base cache-write rate applies, not zero.
    expect(abs(requestCost(claude, input: 250_000, cachedInput: 0, output: 0,
                           cacheWrite5m: 1_000, cacheWrite1h: 0) - (250_000 * 6e-6 + 1_000 * 3.75e-6)) < 1e-9,
           "request cost: a tier without a cache-write rate falls back to the base one")
    expect(abs(requestCost(claude, input: 250_000, cachedInput: 0, output: 0,
                           cacheWrite5m: 0, cacheWrite1h: 1_000) - (250_000 * 6e-6 + 1_000 * 1.2e-5)) < 1e-9,
           "request cost: above the threshold 1-hour writes use the tier's 1-hour rate")
    expect(abs(requestCost(claude, input: 1_000, cachedInput: 0, output: 0,
                           cacheWrite5m: 150_000, cacheWrite1h: 100_000)
               - (1_000 * 6e-6 + 150_000 * 3.75e-6 + 100_000 * 1.2e-5)) < 1e-9,
           "request cost: cache writes alone can push the prompt over the threshold")
    let noCacheRates = ModelPrice(input: 1e-6, output: 2e-6)
    expect(abs(requestCost(noCacheRates, input: 1_000_000, cachedInput: 1_000_000, output: 0,
                           cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000) - 3.0) < 1e-9,
           "request cost: absent cache rates fall back to the input rate")

    // Turn cost (Codex): component-less totals are priced at the input rate.
    let lunaTurn = CodexTurn(timestamp: now, inputTokens: 2_000_000, cachedInputTokens: 1_000_000,
                             outputTokens: 1_000_000, totalTokens: 3_000_000, model: "gpt-5.6-luna")
    expect(abs((costOfCodexTurn(lunaTurn, priceBook: book) ?? -1) - 1.42) < 1e-9, "codex cost: luna turn")
    let degenTurn = CodexTurn(timestamp: now, inputTokens: 0, cachedInputTokens: 0,
                              outputTokens: 0, totalTokens: 1_000_000, model: "gpt-5.6-luna")
    expect(abs((costOfCodexTurn(degenTurn, priceBook: book) ?? -1) - 0.20) < 1e-9,
           "codex cost: component-less total priced at input rate (ambient sessions)")
    let mystery = CodexTurn(timestamp: now, inputTokens: 10, cachedInputTokens: 0,
                            outputTokens: 10, totalTokens: 20, model: "codex-auto-review")
    expect(costOfCodexTurn(mystery, priceBook: book) == nil, "codex cost: unknown model has no cost")
    expect(costOfCodexTurn(lunaTurn, priceBook: nil) == nil, "codex cost: no price book has no cost")

    // Aggregation.
    let solTurn = CodexTurn(timestamp: now, inputTokens: 200_000, cachedInputTokens: 0,
                            outputTokens: 100_000, totalTokens: 300_000, model: "gpt-5.6-sol")
    let priced = aggregateCodexUsage(turnsBySession: ["s.jsonl": [lunaTurn, solTurn]],
                                     priceBook: book, now: now, calendar: cal)
    expect(priced.pricesAvailable, "codex agg: pricesAvailable with a book")
    expect(abs(priced.todayCost - 5.42) < 1e-9, "codex agg: today cost sums priced turns")
    expectEqual(priced.unpricedModelCount, 0, "codex agg: nothing unpriced")
    expect(!priced.todayHasUnpriced && !priced.last7DaysHasUnpriced, "codex agg: no lower-bound flags")
    expectEqual(priced.perModel.count, 2, "codex agg: per-model breakdown has both models")
    expectEqual(priced.perModel.first?.model, "gpt-5.6-sol", "codex agg: per-model sorted by cost desc")

    // An unpriced model: tokens count, cost does not, totals become lower bounds.
    let mixed = aggregateCodexUsage(turnsBySession: ["s.jsonl": [lunaTurn, mystery, mystery]],
                                    priceBook: book, now: now, calendar: cal)
    expect(abs(mixed.todayCost - 1.42) < 1e-9, "codex agg: unpriced turns add no cost")
    expectEqual(mixed.todayTotal, 3_000_040, "codex agg: unpriced turns still count as tokens")
    expectEqual(mixed.unpricedModelCount, 1, "codex agg: the same unpriced model counts once")
    expect(mixed.todayHasUnpriced && mixed.last7DaysHasUnpriced && mixed.last30DaysHasUnpriced
           && mixed.monthToDateHasUnpriced, "codex agg: every window containing it is a lower bound")
    let unpricedRow = mixed.perModel.first { $0.model == "codex-auto-review" }
    expect(unpricedRow != nil && unpricedRow?.cost == nil, "codex agg: unpriced model row has no cost")
    expectEqual(mixed.perModel.last?.model, "codex-auto-review", "codex agg: unpriced rows sort after priced ones")

    // A model outside a window does not make that window a lower bound.
    let old = CodexTurn(timestamp: cal.date(byAdding: .day, value: -20, to: now)!, inputTokens: 5, cachedInputTokens: 0,
                        outputTokens: 5, totalTokens: 10, model: "codex-auto-review")
    let aged = aggregateCodexUsage(turnsBySession: ["s.jsonl": [lunaTurn, old]], priceBook: book, now: now, calendar: cal)
    expect(!aged.todayHasUnpriced && !aged.last7DaysHasUnpriced, "codex agg: old unpriced turn leaves today/7d exact")
    expect(aged.last30DaysHasUnpriced, "codex agg: but the 30-day total is a lower bound")

    // No price book at all: tokens only, and the summary says why costs are absent.
    let none = aggregateCodexUsage(turnsBySession: ["s.jsonl": [lunaTurn]], priceBook: nil, now: now, calendar: cal)
    expect(!none.pricesAvailable, "codex agg: no book → pricesAvailable false")
    expectEqual(none.todayTotal, 3_000_000, "codex agg: no book still counts tokens")
    expectEqual(none.todayCost, 0, "codex agg: no book → zero cost")
    expectEqual(none.unpricedModelCount, 0, "codex agg: no book does not report per-model unpriced counts")
    expect(none.perModel.first?.cost == nil, "codex agg: no book → no per-model cost")
}

func testBudgetBarometer() {
    expectEqual(budgetBand(monthCost: 79, budget: 100), .ok, "budget: under budget → green")
    expectEqual(budgetBand(monthCost: 100, budget: 100), .ok, "budget: at budget → green")
    expectEqual(budgetBand(monthCost: 150, budget: 100), .warn, "budget: 1-2x budget → yellow")
    expectEqual(budgetBand(monthCost: 201, budget: 100), .critical, "budget: over 2x budget → red")
    expectEqual(budgetBand(monthCost: 999, budget: 0), .ok, "budget: zero budget never alarms")
    expectEqual(budgetFillPercent(monthCost: 79, budget: 100), 79, "budget: fill percent = cost/budget")
    expectEqual(budgetFillPercent(monthCost: 250, budget: 100), 100, "budget: fill capped at 100")
}

func testFormatCostAndTokens() {
    expectEqual(formatCost(0), "$0.00", "formatCost: zero")
    expectEqual(formatCost(3.456), "$3.46", "formatCost: under $10 two decimals")
    expectEqual(formatCost(12.34), "$12.3", "formatCost: under $100 one decimal")
    expectEqual(formatCost(123.4), "$123", "formatCost: over $100 whole dollars")

    expectEqual(formatTokens(0), "0", "formatTokens: zero")
    expectEqual(formatTokens(950), "950", "formatTokens: sub-thousand stays raw")
    expectEqual(formatTokens(1_500), "1.5K", "formatTokens: thousands one decimal")
    expectEqual(formatTokens(12_345), "12.3K", "formatTokens: tens of thousands")
    expectEqual(formatTokens(123_456), "123K", "formatTokens: hundreds of thousands drop decimal")
    expectEqual(formatTokens(3_456_789), "3.5M", "formatTokens: millions")
    expectEqual(formatTokens(21_000_000), "21M", "formatTokens: trailing .0 dropped")
    expectEqual(formatTokens(1_234_567_890), "1.2B", "formatTokens: billions")
    // Pin the locale: a bare NumberFormatter follows Locale.current, so this
    // would fail on a de_DE machine ("3.456.789") against a green patch.
    expectEqual(formatTokensLong(3_456_789, locale: Locale(identifier: "en_US")), "3,456,789",
                "formatTokensLong: grouped (en_US)")
    expectEqual(formatTokensLong(3_456_789, locale: Locale(identifier: "de_DE")), "3.456.789",
                "formatTokensLong: grouping follows the injected locale")
}

// MARK: - Tests: Codex plan usage (ChatGPT spend control)

func testCodexPlanUsageParse() {
    let whamBody = """
    {"user_id":"user-x","plan_type":"business","rate_limit":null,
     "credits":{"has_credits":true,"unlimited":false,"balance":null},
     "spend_control":{"reached":false,"individual_limit":{
       "source":"workspace_spend_controls",
       "limit":"4300","used":"3604.349905371666","remaining":"695.650094628334",
       "used_percent":84,"remaining_percent":16,
       "reset_after_seconds":380033,"reset_at":1788220801}}}
    """.data(using: .utf8)!
    if let plan = CodexPlanUsage.parse(whamBody) {
        expectEqual(plan.usedPercent, 84, "plan: used_percent parsed")
        expect(abs(plan.limitAmount - 4300) < 0.001, "plan: string limit parsed to Double")
        expect(abs(plan.usedAmount - 3604.3499) < 0.001, "plan: string used parsed")
        expect(abs(plan.remainingAmount - 695.6501) < 0.001, "plan: string remaining parsed")
        expectEqual(plan.resetsAt, Date(timeIntervalSince1970: 1788220801), "plan: reset_at epoch parsed")
        expect(!plan.reached, "plan: reached false")
        expectEqual(plan.planType, "business", "plan: top-level plan_type parsed for the dropdown badge")
    } else {
        expect(false, "plan: real wham/usage body parses")
    }

    expect(CodexPlanUsage.parse("{\"plan_type\":\"business\",\"spend_control\":null}".data(using: .utf8)!) == nil,
           "plan: null spend_control → nil (fall back to budget)")
    expect(CodexPlanUsage.parse("{}".data(using: .utf8)!) == nil, "plan: empty body → nil")

    let numericBody = """
    {"spend_control":{"reached":true,"individual_limit":{"limit":100,"used":100}}}
    """.data(using: .utf8)!
    if let capped = CodexPlanUsage.parse(numericBody) {
        expectEqual(capped.usedPercent, 100, "plan: percent derived when used_percent absent")
        expect(capped.reached, "plan: reached true propagates")
    } else {
        expect(false, "plan: numeric credits also parse")
    }
}

func testMenuBarShortDate() {
    let (cal, _) = codexTestCalendar()
    let resetDate = cal.date(from: DateComponents(year: 2026, month: 8, day: 31))!
    expectEqual(menuBarShortDate(resetDate, locale: Locale(identifier: "en_US"), timeZone: cal.timeZone),
                "8/31", "menuBarShortDate: en_US month/day")
    expectEqual(menuBarShortDate(nil), "–", "menuBarShortDate: nil date dashes")
}

// MARK: - Tests: Remaining-capacity layout helpers

func testMenuBarCountdown() {
    let (_, now) = codexTestCalendar()
    func inSecs(_ s: TimeInterval) -> Date { now.addingTimeInterval(s) }
    expectEqual(menuBarCountdown(to: nil, from: now), "–", "countdown: nil → dash")
    expectEqual(menuBarCountdown(to: inSecs(30), from: now), "<1m", "countdown: under a minute")
    expectEqual(menuBarCountdown(to: inSecs(-100), from: now), "<1m", "countdown: past date clamps")
    expectEqual(menuBarCountdown(to: inSecs(38 * 60), from: now), "38m", "countdown: minutes only")
    expectEqual(menuBarCountdown(to: inSecs(2 * 3600 + 14 * 60), from: now), "2h14m", "countdown: hours + minutes")
    expectEqual(menuBarCountdown(to: inSecs(3 * 3600), from: now), "3h", "countdown: whole hours drop minutes")
    expectEqual(menuBarCountdown(to: inSecs(4 * 86400 + 9 * 3600 + 30 * 60), from: now), "4d9h",
                "countdown: days + hours, minutes dropped")
    expectEqual(menuBarCountdown(to: inSecs(5 * 86400 + 20 * 60), from: now), "5d", "countdown: whole days drop hours")
}

func testStartOfNextMonth() {
    let (cal, now) = codexTestCalendar()   // 2026-08-26 14:00 Denver
    let next = startOfNextMonth(after: now, calendar: cal)
    expectEqual(next, cal.date(from: DateComponents(year: 2026, month: 9, day: 1)), "next month: Sep 1 local midnight")
    let dec = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!
    expectEqual(startOfNextMonth(after: dec, calendar: cal),
                cal.date(from: DateComponents(year: 2027, month: 1, day: 1)), "next month: year rollover")
}

func testMenuBarStyleNormalize() {
    expectEqual(MenuBarStyle.normalize(nil), .grid, "style: absent → grid (pre-existing layout)")
    expectEqual(MenuBarStyle.normalize("bogus"), .grid, "style: unknown → grid")
    expectEqual(MenuBarStyle.normalize("remaining"), .remaining, "style: remaining round-trips")
    expectEqual(MenuBarStyle.normalize("centerDash"), .centerDash, "style: center dash round-trips")
    expectEqual(MenuBarStyle.defaultStyle, .grid, "style: default stays the historical grid")
}

// MARK: - Tests: provider visibility

func testProviderVisibilityDefaults() {
    expect(ProviderVisibility.both.isVisible(.claude) && ProviderVisibility.both.isVisible(.codex),
           "visibility: .both shows both providers")
    expectEqual(ProviderVisibility.normalize(claude: true, codex: true), .both,
                "visibility: both stored on round-trips")
    expectEqual(ProviderVisibility.normalize(claude: true, codex: false), .claudeOnly,
                "visibility: Claude-only round-trips")
    expectEqual(ProviderVisibility.normalize(claude: false, codex: true),
                ProviderVisibility(claude: false, codex: true), "visibility: Codex-only round-trips")
    // Impossible state (hand-edited defaults) repairs to the app's original behaviour.
    expectEqual(ProviderVisibility.normalize(claude: false, codex: false), .claudeOnly,
                "visibility: neither visible repairs to Claude-only")
}

func testProviderVisibilityToggling() {
    let both = ProviderVisibility.both
    expect(both.canToggle(.claude) && both.canToggle(.codex), "visibility: with both on, either may be hidden")
    expectEqual(both.toggling(.claude), ProviderVisibility(claude: false, codex: true),
                "visibility: hiding Claude leaves Codex")
    expectEqual(both.toggling(.codex), .claudeOnly, "visibility: hiding Codex leaves Claude")

    // The last visible provider cannot be hidden — the menu disables that item.
    let claudeOnly = ProviderVisibility.claudeOnly
    expect(!claudeOnly.canToggle(.claude), "visibility: last provider (Claude) cannot be hidden")
    expect(claudeOnly.toggling(.claude) == nil, "visibility: hiding the last provider returns nil")
    expect(claudeOnly.canToggle(.codex), "visibility: the hidden provider can always be turned back on")
    expectEqual(claudeOnly.toggling(.codex), .both, "visibility: turning Codex back on restores both")

    let codexOnly = ProviderVisibility(claude: false, codex: true)
    expect(!codexOnly.canToggle(.codex), "visibility: last provider (Codex) cannot be hidden")
    expectEqual(codexOnly.toggling(.claude), .both, "visibility: turning Claude back on restores both")
}

// MARK: - Tests: window edge cases

/// Windows are built with Calendar arithmetic rather than 86_400-second math, so
/// they must survive a DST transition. America/Denver falls back on 2026-11-01.
func testSevenDayWindowCrossesDST() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 14))!

    func turn(_ date: Date, _ total: Int) -> CodexTurn {
        CodexTurn(timestamp: date, inputTokens: total, cachedInputTokens: 0,
                  outputTokens: 0, totalTokens: total)
    }
    // Window start is local midnight 6 days back: 2026-10-28 00:00 MDT.
    let insideEdge = cal.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 0, minute: 30))!
    let outsideEdge = cal.date(from: DateComponents(year: 2026, month: 10, day: 27, hour: 23, minute: 30))!
    let summary = aggregateCodexUsage(
        turnsBySession: ["a.jsonl": [turn(insideEdge, 100), turn(outsideEdge, 900)]],
        now: now, calendar: cal)
    expectEqual(summary.last7DaysTotal, 100,
                "DST: 7-day window starts at local midnight 6 days back, not now minus 7x86400")
    expectEqual(summary.last30DaysTotal, 1000, "DST: both turns are inside the 30-day window")
}

/// month-to-date on the 1st: only today counts, even though the 30-day window
/// still reaches back into the previous month.
func testMonthToDateOnFirstOfMonth() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let now = cal.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 0, minute: 30))!

    func turn(_ date: Date, _ total: Int) -> CodexTurn {
        CodexTurn(timestamp: date, inputTokens: total, cachedInputTokens: 0,
                  outputTokens: 0, totalTokens: total)
    }
    let thisMonth = cal.date(from: DateComponents(year: 2026, month: 9, day: 1, hour: 0, minute: 10))!
    let lastMonth = cal.date(from: DateComponents(year: 2026, month: 8, day: 31, hour: 23, minute: 50))!
    let summary = aggregateCodexUsage(
        turnsBySession: ["a.jsonl": [turn(thisMonth, 10), turn(lastMonth, 500)]],
        now: now, calendar: cal)
    expectEqual(summary.monthToDateTotal, 10, "MTD on the 1st excludes 10 minutes earlier in the previous month")
    expectEqual(summary.last30DaysTotal, 510, "the 30-day window still includes the previous month")
    expectEqual(summary.todayTotal, 10, "today starts at local midnight")
}

/// A clock-skewed or mis-stamped future line must not count anywhere — and must
/// not advertise recent activity while every window reads zero.
func testFutureDatedTurnIsIgnored() {
    let (cal, now) = codexTestCalendar()
    let future = cal.date(byAdding: .hour, value: 3, to: now)!
    let summary = aggregateCodexUsage(
        turnsBySession: ["a.jsonl": [
            CodexTurn(timestamp: future, inputTokens: 999, cachedInputTokens: 0,
                      outputTokens: 999, totalTokens: 999)]],
        now: now, calendar: cal)
    expectEqual(summary.todayTotal, 0, "future turn excluded from today")
    expectEqual(summary.last30DaysTotal, 0, "future turn excluded from every window")
    expect(summary.lastActivity == nil, "future turn does not set lastActivity")
}

/// A limits-only token_count event (payload.info null) still reports rate_limits.
func testLimitsOnlyLineStillReportsLimits() {
    let limitsOnly = """
    {"timestamp":"2026-08-26T19:34:25.107Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"plan_type":"business","spend_control_reached":true}}}
    """
    guard let parsed = parseCodexLine(limitsOnly) else {
        expect(false, "limits-only token_count line parses")
        return
    }
    expect(parsed.turn == nil, "limits-only line yields no turn")
    expectEqual(parsed.limitStatus?.spendControlReached, true, "limits-only line still reports spend_control_reached")
    expect(parsed.limitStatus?.isLimited == true, "limits-only line flags as limited")
}

/// Defensive branches in the spend-control parser: malformed and out-of-range
/// values must degrade rather than surface a wrong gauge.
func testCodexPlanParseOutcome() {
    func outcome(_ s: String) -> CodexPlanUsage.ParseOutcome { CodexPlanUsage.parseOutcome(s.data(using: .utf8)!) }
    expectEqual(outcome(#"{"plan_type":"plus"}"#), .noSpendControl, "outcome: no spend_control key is a plan without a limit")
    expectEqual(outcome(#"{"plan_type":"plus","spend_control":null}"#), .noSpendControl, "outcome: null spend_control is a plan without a limit")
    expectEqual(outcome(#"{"plan_type":"plus","spend_control":{"reached":false}}"#), .noSpendControl, "outcome: no individual_limit key is a plan without a limit")
    expectEqual(outcome(#"{"plan_type":"plus","spend_control":{"individual_limit":null}}"#), .noSpendControl, "outcome: null individual_limit is a plan without a limit")
    expectEqual(outcome(#"{"spend_control":{"individual_limit":{"used":"1"}}}"#), .badShape, "outcome: limit missing is a changed shape")
    expectEqual(outcome(#"{"spend_control":{"individual_limit":{"limit":"5"}}}"#), .badShape, "outcome: used missing is a changed shape")
    expectEqual(outcome(#"{"spend_control":{"individual_limit":"4300"}}"#), .badShape, "outcome: non-dictionary limit is a changed shape")
    expectEqual(outcome(#"{"spend_control":"x"}"#), .badShape, "outcome: non-dictionary spend_control is a changed shape")
    expectEqual(outcome("{}"), .badShape, "outcome: an empty object is not a usage response")
    expectEqual(outcome(#"{"error":{"message":"rate limited"}}"#), .badShape, "outcome: an error envelope is not a usage response")
    expectEqual(outcome(#"{"spend_control":null}"#), .badShape, "outcome: no plan_type means the body is not trusted to say 'no limit'")
    expect({ if case .parsed = outcome(#"{"spend_control":{"individual_limit":{"limit":"5","used":"1"}}}"#) { return true }; return false }(),
           "outcome: a real limit parses even without plan_type")
    expectEqual(outcome("not json"), .badShape, "outcome: a body that is not a JSON object is a changed shape")
    if case .parsed(let p) = outcome(#"{"spend_control":{"individual_limit":{"limit":"10","used":"5"}}}"#) {
        expectEqual(p.usedPercent, 50, "outcome: valid limit parses")
    } else { expect(false, "outcome: valid limit parses") }
    expect(CodexPlanUsage.parse(#"{"spend_control":{"individual_limit":{"used":"1"}}}"#.data(using: .utf8)!) == nil,
           "outcome: parse() stays nil for a malformed limit")
    expectEqual(codexLimitFailureText("bad_shape").severity, .warning, "outcome: bad_shape is a warning issue")
    expect(!isTransientFailure("bad_shape"), "outcome: bad_shape raises immediately")
}

func testCodexPlanUsageDefensiveBranches() {
    // Grouped numerals are not Double-parseable; nil means "fall back to budget".
    expect(CodexPlanUsage.parse(#"{"spend_control":{"individual_limit":{"limit":"4,300","used":"100"}}}"#
        .data(using: .utf8)!) == nil, "plan: grouped numeral limit degrades to nil rather than a wrong number")

    if let zero = CodexPlanUsage.parse(#"{"spend_control":{"individual_limit":{"limit":0,"used":50}}}"#
        .data(using: .utf8)!) {
        expectEqual(zero.usedPercent, 0, "plan: zero limit never divides by zero")
        expect(zero.remainingAmount == 0, "plan: remaining floors at zero when used exceeds limit")
    } else {
        expect(false, "plan: zero limit still parses")
    }

    if let over = CodexPlanUsage.parse(#"{"spend_control":{"individual_limit":{"limit":100,"used":250,"used_percent":250}}}"#
        .data(using: .utf8)!) {
        expectEqual(over.usedPercent, 100, "plan: out-of-range used_percent clamps to 100")
    } else {
        expect(false, "plan: over-limit body still parses")
    }
}

// MARK: - Tests: dropdown (daily series, pace, cards)

/// en_US time formats put U+202F before AM/PM; compare against plain spaces.
func plainSpaces(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }

func testCodexDailySeries() {
    let (cal, now) = codexTestCalendar()   // 2026-08-26 14:00 Denver
    func turn(daysAgo: Int, hour: Int, total: Int) -> CodexTurn {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        return CodexTurn(timestamp: cal.date(byAdding: .hour, value: hour, to: day)!, inputTokens: total,
                         cachedInputTokens: 0, outputTokens: 0, totalTokens: total)
    }
    let summary = aggregateCodexUsage(turnsBySession: ["a.jsonl": [
        turn(daysAgo: 0, hour: 9, total: 100), turn(daysAgo: 0, hour: 1, total: 50),
        turn(daysAgo: 29, hour: 3, total: 7), turn(daysAgo: 30, hour: 3, total: 999)]],
        now: now, calendar: cal)
    expectEqual(summary.daily.count, 30, "daily: one entry per day of the 30-day window")
    expectEqual(summary.daily.last?.totalTokens, 150, "daily: today's turns land in the last entry")
    expectEqual(summary.daily.first?.totalTokens, 7, "daily: 29 days back is the first entry; 30 is outside")
    expectEqual(summary.daily.first?.day, cal.date(byAdding: .day, value: -29, to: cal.startOfDay(for: now)),
                "daily: entries start at local midnight")
    expectEqual(summary.daily.map(\.totalTokens).reduce(0, +), summary.last30DaysTotal,
                "daily: entries sum to the 30-day total")
    expect(aggregateCodexUsage(turnsBySession: [:], now: now, calendar: cal).daily.allSatisfy { $0.totalTokens == 0 },
           "daily: no turns still yields a zero-filled series")
}

/// The fall-back day is 25 hours long; a late turn on it must not slide into
/// the next day the way 86_400-second bucketing would.
func testCodexDailySeriesAcrossDST() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Denver")!
    let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 14))!
    let late = cal.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 30))!
    let summary = aggregateCodexUsage(turnsBySession: ["a.jsonl": [
        CodexTurn(timestamp: late, inputTokens: 5, cachedInputTokens: 0, outputTokens: 0, totalTokens: 5)]],
        now: now, calendar: cal)
    expectEqual(summary.daily.firstIndex { $0.totalTokens == 5 }, 27,
                "daily DST: 23:30 on Nov 1 stays on Nov 1 (index 27; Nov 3 is 29)")
}

func testUsagePace() {
    let (cal, now) = codexTestCalendar()
    // 5h window with 1h left: 80% elapsed.
    guard let pace = usagePace(usedPercent: 40, resetsAt: now.addingTimeInterval(3600),
                               windowLength: UsageWindow.fiveHours, now: now) else {
        expect(false, "pace: computes for a live window")
        return
    }
    expect(abs(pace.elapsedFraction - 0.8) < 1e-9, "pace: elapsed share from reset minus window length")
    expect(abs(pace.expectedPercent - 80) < 1e-9, "pace: even-burn point = elapsed share")
    expect(abs((pace.projectedPercent ?? 0) - 50) < 1e-9, "pace: projection = used ÷ elapsed share")
    expect(pace.runsOutAt == nil, "pace: no run-out while the projection stays under 100")

    // 60% after 1h of 5h: the remaining 40% goes in 40 minutes at that rate.
    let hot = usagePace(usedPercent: 60, resetsAt: now.addingTimeInterval(4 * 3600),
                        windowLength: UsageWindow.fiveHours, now: now)
    expectEqual(hot?.runsOutAt, now.addingTimeInterval(40 * 60), "pace: run-out = remaining ÷ (used ÷ elapsed)")
    expect(usagePace(usedPercent: 100, resetsAt: now.addingTimeInterval(3600), windowLength: UsageWindow.fiveHours,
                     now: now)?.runsOutAt == nil, "pace: no run-out once the limit is already hit")

    // 1h into a week is under the 3% floor: marker yes, projection no.
    let early = usagePace(usedPercent: 5, resetsAt: now.addingTimeInterval(UsageWindow.week - 3600),
                          windowLength: UsageWindow.week, now: now)
    expect(early != nil && early?.projectedPercent == nil, "pace: no projection before 3% of the window")

    expect(usagePace(usedPercent: 50, resetsAt: nil, windowLength: UsageWindow.week, now: now) == nil,
           "pace: unknown reset → nil")
    expect(usagePace(usedPercent: 50, resetsAt: now.addingTimeInterval(-60), windowLength: UsageWindow.week,
                     now: now) == nil, "pace: past reset → nil")
    expectEqual(usagePace(usedPercent: 10, resetsAt: now.addingTimeInterval(2 * UsageWindow.week),
                          windowLength: UsageWindow.week, now: now)?.elapsedFraction, 0,
                "pace: a reset beyond one window pins elapsed at zero instead of going negative")

    // Monthly window is calendar-based: Jul 31 14:00 → Aug 31 14:00 is 31 days.
    let monthlyReset = cal.date(from: DateComponents(year: 2026, month: 8, day: 31, hour: 14))!
    let monthly = monthlyUsagePace(usedPercent: 50, resetsAt: monthlyReset, now: now, calendar: cal)
    expect(abs((monthly?.elapsedFraction ?? 0) - 26.0 / 31.0) < 1e-9,
           "pace: monthly window starts one calendar month before its reset")
}

func testPaceStatusWording() {
    let (_, now) = codexTestCalendar()
    func pace(_ expected: Double, projected: Double?, runsOut: Date? = nil) -> UsagePace {
        UsagePace(elapsedFraction: expected / 100, expectedPercent: expected,
                  projectedPercent: projected, runsOutAt: runsOut)
    }
    expectEqual(paceStatus(pace: pace(50, projected: 102), usedPercent: 51, limitReached: false, now: now),
                UsageStatusText("On pace", .normal), "pace text: within 2 points reads On pace")
    expectEqual(paceStatus(pace: pace(50, projected: 72), usedPercent: 36, limitReached: false, now: now),
                UsageStatusText("14% in reserve", .normal), "pace text: under the even line reports the reserve")
    expectEqual(paceStatus(pace: pace(40, projected: 150, runsOut: now.addingTimeInterval(2 * 3600 + 10 * 60)),
                           usedPercent: 60, limitReached: false, now: now),
                UsageStatusText("Runs out in 2h 10m", .warning), "pace text: over the line says when it runs out")
    expectEqual(paceStatus(pace: nil, usedPercent: 100, limitReached: true, now: now),
                UsageStatusText("Limit reached", .critical), "pace text: a hit limit wins over pace")
    expect(paceStatus(pace: pace(1, projected: nil), usedPercent: 3, limitReached: false, now: now) == nil,
           "pace text: silent before a projection exists")
}

func testDropdownTimeText() {
    let (cal, now) = codexTestCalendar()   // Wed 2026-08-26 14:00 Denver
    let en = Locale(identifier: "en_US")
    expectEqual(detailCountdown(to: now.addingTimeInterval(2 * 3600 + 14 * 60), from: now), "2h 14m",
                "detail countdown: spaced units")
    expectEqual(detailCountdown(to: now.addingTimeInterval(4 * 86400 + 9 * 3600), from: now), "4d 9h",
                "detail countdown: days and hours")
    expectEqual(detailCountdown(to: now.addingTimeInterval(38 * 60), from: now), "38m", "detail countdown: minutes")

    let tonight = cal.date(from: DateComponents(year: 2026, month: 8, day: 26, hour: 18, minute: 30))!
    expectEqual(plainSpaces(resetClockText(tonight, now: now, calendar: cal, locale: en)), "6:30 PM",
                "clock text: later today is the time alone")
    let monday = cal.date(from: DateComponents(year: 2026, month: 8, day: 31, hour: 14))!
    expectEqual(plainSpaces(resetClockText(monday, now: now, calendar: cal, locale: en)), "Mon 2:00 PM",
                "clock text: within six days adds the weekday")
    let nextWed = cal.date(from: DateComponents(year: 2026, month: 9, day: 2, hour: 13))!
    expectEqual(resetClockText(nextWed, now: now, calendar: cal, locale: en), "Sep 2",
                "clock text: a week out uses the date, so a Wednesday reset can't read as today")
    expectEqual(plainSpaces(resetSentence(tonight, now: now, calendar: cal, locale: en)),
                "Resets in 4h 30m · 6:30 PM", "reset sentence: countdown, then clock time")
    expectEqual(resetSentence(nil, now: now), "Reset time not reported", "reset sentence: unknown reset")
    expectEqual(resetSentence(now.addingTimeInterval(20), now: now), "Resetting now", "reset sentence: imminent")

    expectEqual(relativeAgo(now.addingTimeInterval(-30), now: now), "just now", "ago: under a minute")
    expectEqual(relativeAgo(now.addingTimeInterval(-4 * 60), now: now), "4m ago", "ago: minutes")
    expectEqual(relativeAgo(now.addingTimeInterval(-3 * 3600), now: now), "3h ago", "ago: hours")
    expectEqual(relativeAgo(now.addingTimeInterval(-50 * 3600), now: now), "2d ago", "ago: days")
}

func meters(_ card: UsageCard) -> [UsageMeter] {
    card.blocks.compactMap { if case .meter(let m) = $0 { return m } else { return nil } }
}

func testClaudeUsageCard() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let snap = UsageSnapshot(
        session: Bucket(percent: 10, resetsAt: now.addingTimeInterval(4 * 3600), label: "5H"),
        weeklyScoped: Bucket(percent: 22, resetsAt: now.addingTimeInterval(4 * 86400), label: "FABLE"),
        weeklyAll: Bucket(percent: 32, resetsAt: now.addingTimeInterval(4 * 86400), label: "WEEK"))
    let card = claudeUsageCard(snapshot: snap, failureReason: nil, updatedAt: now.addingTimeInterval(-120),
                               now: now, calendar: cal, locale: en)
    expectEqual(card.freshness, "Updated 2m ago", "claude card: freshness line")
    let m = meters(card)
    expectEqual(m.map(\.title), ["Session", "Weekly", "Weekly"], "claude card: session, weekly, model-scoped week")
    expectEqual(m.map { $0.subtitle ?? "" }, ["5-hour", "all models", "Fable only"], "claude card: subtitles name the window")
    expectEqual(m.first?.valueText, "10% used", "claude card: value reads percent used, like claude.ai")
    // 1h into the 5h window: 10% used against 20% expected.
    expectEqual(m.first?.status, UsageStatusText("10% in reserve", .normal), "claude card: session pace verdict")
    expect(abs((m.first?.paceMarkerPercent ?? 0) - 20) < 1e-9, "claude card: marker at the even-burn point")

    let noScoped = claudeUsageCard(snapshot: UsageSnapshot(session: snap.session, weeklyScoped: nil,
                                                           weeklyAll: snap.weeklyAll),
                                   failureReason: nil, updatedAt: now, now: now)
    expectEqual(meters(noScoped).count, 2, "claude card: no model-scoped bucket, no third meter")

    let failed = claudeUsageCard(snapshot: nil, failureReason: "http_401", updatedAt: now, now: now)
    expectEqual(failed.blocks, [.note("Usage unavailable")],
                "claude card: a failed fetch is one quiet note; the cause is in the Issues section")
    let waiting = claudeUsageCard(snapshot: nil, failureReason: nil, updatedAt: nil, now: now)
    expect(waiting.freshness == nil, "claude card: no freshness before the first fetch")
    expectEqual(waiting.blocks, [.note("Waiting for first fetch…")], "claude card: waiting note")
}

func testUsageBasedSpendParse() {
    let snap = UsageSnapshot.parse(usageBasedFixture.data(using: .utf8)!)
    expect(snap != nil, "usage-based fixture: parse must not be bad_shape")
    guard let snap else { return }
    expect(snap.session == nil && snap.weeklyAll == nil, "usage-based: no plan buckets")
    expectEqual(snap.spend, Spend(usedMinor: 610, limitMinor: 100_000, currency: "USD", exponent: 2),
                "usage-based: spend parsed from spend.used / spend.limit")
    expectEqual(snap.spend?.percent, 1, "usage-based: 0.61% rounds to 1")

    // Documented reset: 00:00 UTC on the 1st of the next calendar month.
    let mid = parseResetDate("2026-12-01T10:00:00+00:00")!
    expectEqual(snap.spend?.nextReset(after: mid), parseResetDate("2027-01-01T00:00:00+00:00"),
                "spend reset: mid-month rolls to the 1st of next month, UTC")
    let lastMinute = parseResetDate("2026-12-31T23:59:00+00:00")!
    expectEqual(snap.spend?.nextReset(after: lastMinute), parseResetDate("2027-01-01T00:00:00+00:00"),
                "spend reset: last minute of the month")
    // 2026-12-01 03:00 UTC is still Nov 30 in Denver; the reset must follow UTC, not local time.
    let denverEvening = parseResetDate("2026-12-01T03:00:00+00:00")!
    expectEqual(snap.spend?.nextReset(after: denverEvening), parseResetDate("2027-01-01T00:00:00+00:00"),
                "spend reset: month boundary is UTC regardless of local time zone")

    // Disabled spend or a missing limit is not a usable budget → still bad_shape.
    let disabled = #"{"limits":[],"spend":{"enabled":false,"used":{"amount_minor":1,"currency":"USD","exponent":2},"limit":{"amount_minor":100,"currency":"USD","exponent":2}}}"#
    expect(UsageSnapshot.parse(disabled.data(using: .utf8)!) == nil, "usage-based: disabled spend is bad_shape")
    let noLimit = #"{"limits":[],"spend":{"enabled":true,"used":{"amount_minor":1,"currency":"USD","exponent":2},"limit":null}}"#
    expect(UsageSnapshot.parse(noLimit.data(using: .utf8)!) == nil, "usage-based: spend without a limit is bad_shape")

    // Plan buckets still win when present; spend rides along without hiding them.
    let both = fullLiveFixture.replacingOccurrences(of: "\"limits\"", with:
        #""spend":{"enabled":true,"used":{"amount_minor":5,"currency":"USD","exponent":2},"limit":{"amount_minor":50,"currency":"USD","exponent":2}},"limits""#)
    expectEqual(UsageSnapshot.parse(both.data(using: .utf8)!)?.session?.percent, 9, "usage-based: plan buckets unaffected by spend")

    // A plan org whose limits[] no longer parses stays bad_shape even when spend is present,
    // so the error surfaces instead of a spend-only view hiding its limits.
    let spendJSON = #""spend":{"enabled":true,"used":{"amount_minor":5,"currency":"USD","exponent":2},"limit":{"amount_minor":50,"currency":"USD","exponent":2}}"#
    let renamedKinds = "{\(spendJSON),\"limits\":[{\"kind\":\"renamed\",\"percent\":9}]}"
    expect(UsageSnapshot.parse(renamedKinds.data(using: .utf8)!) == nil, "plan org: unknown limit kinds + spend is bad_shape")
    let weeklyScopedOnly = "{\(spendJSON),\"limits\":[{\"kind\":\"weekly_scoped\",\"percent\":90,\"model\":\"fable\"}]}"
    expect(UsageSnapshot.parse(weeklyScopedOnly.data(using: .utf8)!) == nil, "plan org: weekly_scoped-only + spend is bad_shape")
    let movedFiveHour = "{\(spendJSON),\"limits\":[],\"five_hour\":{\"pct\":9}}"
    expect(UsageSnapshot.parse(movedFiveHour.data(using: .utf8)!) == nil, "plan org: unparseable five_hour + spend is bad_shape")

    // used is rescaled to limit's exponent; a different currency is unusable.
    let mixedExp = #"{"limits":[],"spend":{"enabled":true,"used":{"amount_minor":61,"currency":"USD","exponent":1},"limit":{"amount_minor":100000,"currency":"USD","exponent":2}}}"#
    expectEqual(UsageSnapshot.parse(mixedExp.data(using: .utf8)!)?.spend?.usedMinor, 610, "spend: used rescaled to limit exponent")
    let mixedCur = #"{"limits":[],"spend":{"enabled":true,"used":{"amount_minor":61,"currency":"EUR","exponent":2},"limit":{"amount_minor":100000,"currency":"USD","exponent":2}}}"#
    expect(UsageSnapshot.parse(mixedCur.data(using: .utf8)!) == nil, "spend: used in another currency is bad_shape")
}

/// Subscription (Pro/Max) orgs must keep the rolling 5-hour and weekly views exactly as
/// before usage-based spend support, whether or not their response also carries `spend`.
func testSubscriptionOrgsUnaffectedBySpend() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let spendJSON = #""spend":{"enabled":true,"used":{"amount_minor":5,"currency":"USD","exponent":2},"limit":{"amount_minor":50,"currency":"USD","exponent":2}}"#

    // Current limits[] shape, with and without spend: same buckets, never spend-only.
    let plain = UsageSnapshot.parse(fullLiveFixture.data(using: .utf8)!)
    let withSpend = UsageSnapshot.parse(fullLiveFixture.replacingOccurrences(of: "\"limits\"", with: "\(spendJSON),\"limits\"").data(using: .utf8)!)
    expect(plain != nil && withSpend != nil, "subscription: parses with and without spend")
    expectEqual(withSpend?.session, plain?.session, "subscription: 5-hour bucket unchanged by spend")
    expectEqual(withSpend?.weeklyAll, plain?.weeklyAll, "subscription: weekly bucket unchanged by spend")
    expectEqual(withSpend?.weeklyScoped, plain?.weeklyScoped, "subscription: scoped weekly unchanged by spend")
    expect(plain?.spendOnly == nil && withSpend?.spendOnly == nil, "subscription: never spend-only")

    // Older five_hour/seven_day shape, with spend: still the plan buckets.
    let legacy = "{\(spendJSON),\"five_hour\":{\"utilization\":42,\"resets_at\":\"2026-08-26T22:00:00+00:00\"},\"seven_day\":{\"utilization\":17,\"resets_at\":null}}"
    let legacySnap = UsageSnapshot.parse(legacy.data(using: .utf8)!)
    expectEqual(legacySnap?.session?.percent, 42, "subscription legacy shape: 5-hour parsed")
    expectEqual(legacySnap?.weeklyAll?.percent, 17, "subscription legacy shape: weekly parsed")
    expect(legacySnap?.spendOnly == nil, "subscription legacy shape: never spend-only")
    // Only the 5-hour window reported (weekly missing) is still a plan org.
    let sessionOnly = UsageSnapshot(session: Bucket(percent: 9, resetsAt: nil, label: "5H"), weeklyScoped: nil, weeklyAll: nil,
                                    spend: Spend(usedMinor: 5, limitMinor: 50, currency: "USD", exponent: 2))
    expect(sessionOnly.spendOnly == nil, "subscription: a 5-hour bucket alone keeps the plan view")

    // Dropdown card: identical Session/Weekly meters with or without spend, and no spend meter.
    let cardPlain = claudeUsageCard(snapshot: plain, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)
    let cardSpend = claudeUsageCard(snapshot: withSpend, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(cardSpend, cardPlain, "subscription card: spend in the response changes nothing")
    expect(meters(cardSpend).contains { $0.title == "Session" }, "subscription card: Session (5-hour) meter shown")
    expect(!meters(cardSpend).contains { $0.title == "Monthly spend" }, "subscription card: no spend meter")
}

func testBudgetMonthLabel() {
    let en = Locale(identifier: "en_US")
    var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
    // The label names the period that is ending, so the reset instant itself belongs to the next month.
    expectEqual(budgetMonthLabel(resetsAt: parseResetDate("2027-01-01T00:00:00+00:00"), calendar: utc, locale: en),
                "DEC", "month label: reset at 00:00 UTC on Jan 1 closes December")
    expectEqual(budgetMonthLabel(resetsAt: parseResetDate("2026-12-01T00:00:00+00:00"), calendar: utc, locale: en),
                "NOV", "month label: Dec 1 reset closes November")
    expectEqual(budgetMonthLabel(resetsAt: nil, calendar: utc, locale: en), "MO", "month label: unknown reset falls back to MO")

    // ChatGPT's reset_at lands one second past UTC midnight (1788220801 = 2026-09-01T00:00:01Z).
    let codexReset = Date(timeIntervalSince1970: 1_788_220_801)
    expectEqual(budgetMonthLabel(resetsAt: codexReset, locale: en), "AUG",
                "month label: a reset at 00:00:01 UTC on Sep 1 still closes August")
    expect(isMonthBoundaryReset(codexReset), "month boundary: a second past midnight still counts")
    // The default is UTC, whatever the local zone: Sep 1 00:00:01 UTC is already Sep 1 in Berlin.
    expectEqual(budgetMonthLabel(resetsAt: codexReset, locale: en), budgetMonthLabel(resetsAt: codexReset, calendar: utc, locale: en),
                "month label: defaults to the UTC calendar")

    // A billing-anniversary reset is not a calendar month: no month name, and no boundary.
    let midMonth = parseResetDate("2026-09-15T00:00:00+00:00")
    expect(!isMonthBoundaryReset(midMonth), "month boundary: the 15th is not one")
    expectEqual(budgetMonthLabel(resetsAt: midMonth, locale: en), "MO", "month label: mid-month reset falls back to MO")
    expect(!isMonthBoundaryReset(nil), "month boundary: unknown reset is not one")
}

func testUsageBasedSpendCard() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let snap = UsageSnapshot.parse(usageBasedFixture.data(using: .utf8)!)
    let card = claudeUsageCard(snapshot: snap, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)
    let m = meters(card)
    expectEqual(m.count, 1, "spend card: one meter, no empty Session/Weekly tracks")
    expectEqual(m.first?.title, "Monthly spend", "spend card: title")
    expectEqual(m.first?.valueText, "$6.10 of $1,000.00", "spend card: used of limit")
    expectEqual(m.first?.fillPercent, 1, "spend card: fill percent")
    expectEqual(m.first?.subtitle, "$993.90 remaining", "spend card: remaining")
    expect(m.first?.detail.hasPrefix("Resets in") == true, "spend card: reset countdown line, like the other meters")
    expectEqual(m.first?.severity, .normal, "spend card: low usage is normal")
    // now = Aug 26 20:00 UTC: 620h of the 744h August window (UTC) have passed → marker at 83.3%.
    expect(abs((m.first?.paceMarkerPercent ?? 0) - 620.0 / 744.0 * 100) < 1e-6, "spend card: pace marker at elapsed share of the UTC month")
    expectEqual(m.first?.status, UsageStatusText("83% in reserve", .normal), "spend card: 0.61% used vs 83.3% expected")

    let over = UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil,
                             spend: Spend(usedMinor: 95_000, limitMinor: 100_000, currency: "USD", exponent: 2))
    let hot = meters(claudeUsageCard(snapshot: over, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en))
    expectEqual(hot.first?.severity, .critical, "spend card: 95% is critical")
    // 95% used at 83.3% of the month → projected 114%, so the run-out verdict applies.
    expectEqual(hot.first?.status?.severity, .warning, "spend card: ahead of pace is a warning")
    expect(hot.first?.status?.text.hasPrefix("Runs out in") == true, "spend card: ahead of pace says when it runs out")
    let spent = UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil,
                              spend: Spend(usedMinor: 100_000, limitMinor: 100_000, currency: "USD", exponent: 2))
    expectEqual(meters(claudeUsageCard(snapshot: spent, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)).first?.status,
                UsageStatusText("Limit reached", .critical), "spend card: budget exhausted")

    // A zero limit (Spend.init accepts one) must not divide by zero in the pace verdict.
    let zero = UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil,
                             spend: Spend(usedMinor: 0, limitMinor: 0, currency: "USD", exponent: 2))
    let z = meters(claudeUsageCard(snapshot: zero, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en))
    expect(z.first?.status?.text.hasPrefix("Runs out") != true, "spend card: zero limit gives no run-out projection")

    // A model-scoped weekly limit keeps the plan card rather than the spend-only view.
    let scoped = UsageSnapshot(session: nil, weeklyScoped: Bucket(percent: 90, resetsAt: nil, label: "FABLE"), weeklyAll: nil,
                               spend: Spend(usedMinor: 5, limitMinor: 50, currency: "USD", exponent: 2))
    expect(meters(claudeUsageCard(snapshot: scoped, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en))
        .contains { $0.title == "Monthly spend" } == false, "spend card: weekly_scoped limit is not hidden behind spend")

    // Amounts use the budget's own currency, in the dropdown and the menu bar.
    let eur = Spend(usedMinor: 610, limitMinor: 100_000, currency: "EUR", exponent: 2)
    expectEqual(eur.formatted(610, locale: en), "€6.10", "spend format: EUR symbol")
    expectEqual(eur.formatted(100_000, locale: en, wholeUnits: true), "€1000", "spend format: whole units, no grouping")
    let usd = Spend(usedMinor: 1060, limitMinor: 100_000, currency: "USD", exponent: 2)
    expectEqual(usd.formatted(1060, locale: en, wholeUnits: true), "$11", "spend format: whole units round")
}

// MARK: - Weekly-only plans (no 5-hour limit)

func testWeeklyOnlyParse() {
    guard let snap = UsageSnapshot.parse(Data(weeklyOnlyFixture.utf8)) else {
        expect(false, "weekly-only: fixture should parse")
        return
    }
    let reset = parseResetDate("2026-12-08T19:00:00+00:00")
    expect(snap.session == nil, "weekly-only: no session bucket")
    expectEqual(snap.weeklyAll?.percent, 32, "weekly-only: weekly_all percent")
    expectEqual(snap.weeklyAll?.resetsAt, reset, "weekly-only: weekly_all reset")
    expectEqual(snap.weeklyScoped, Bucket(percent: 1, resetsAt: reset, label: "FABLE"), "weekly-only: scoped week")
    expect(snap.spend == nil, "weekly-only: disabled spend with no limit is ignored")
    expect(snap.spendOnly == nil, "weekly-only: not a usage-based org")
    expect(snap.isWeeklyOnly, "weekly-only: no session + weekly buckets reads as weekly-only")
    expectEqual(snap.weekByProduct, [WeekShare(name: "Claude Code", percent: 100), WeekShare(name: "Chats", percent: 0),
                                     WeekShare(name: "Cowork", percent: 0), WeekShare(name: "Other", percent: 0)],
                "weekly-only: product breakdown in response order")

    for (name, fixture) in [("full", fullLiveFixture), ("fallback", fallbackFixture), ("usage-based", usageBasedFixture)] {
        expect(UsageSnapshot.parse(Data(fixture.utf8))?.isWeeklyOnly == false,
               "weekly-only: \(name) fixture is not weekly-only")
    }
    expectEqual(UsageSnapshot.parse(Data(fullLiveFixture.utf8))?.weekByProduct, [],
                "weekly-only: no breakdown in the response → empty")

    let legacy = #"{"five_hour":null,"seven_day":{"utilization":32,"resets_at":"2026-12-08T19:00:00+00:00"}}"#
    expect(UsageSnapshot.parse(Data(legacy.utf8))?.isWeeklyOnly == true,
           "weekly-only: legacy shape with a null five_hour is weekly-only")

    let malformed = """
    {"limits":[{"kind":"weekly_all","percent":32,"resets_at":"2026-12-08T19:00:00+00:00","scope":null}],
     "seven_day_breakdown":{"rows":[{"display_name":"Chats"},{"percent":5},{"display_name":"Other","percent":7}]}}
    """
    expectEqual(UsageSnapshot.parse(Data(malformed.utf8))?.weekByProduct, [WeekShare(name: "Other", percent: 7)],
                "weekly-only: breakdown rows missing a name or percent are skipped")
}

func testBindingWeekly() {
    func bucket(_ percent: Int, _ label: String) -> Bucket { Bucket(percent: percent, resetsAt: nil, label: label) }
    let all = bucket(32, "WEEK")
    expectEqual(UsageSnapshot(session: nil, weeklyScoped: bucket(1, "FABLE"), weeklyAll: all).bindingWeekly, all,
                "binding week: the all-models week when it is further along")
    expectEqual(UsageSnapshot(session: nil, weeklyScoped: bucket(60, "FABLE"), weeklyAll: all).bindingWeekly,
                bucket(60, "FABLE"), "binding week: the scoped week when it is further along")
    expectEqual(UsageSnapshot(session: nil, weeklyScoped: bucket(32, "FABLE"), weeklyAll: all).bindingWeekly, all,
                "binding week: a tie keeps the all-models week")
    expectEqual(UsageSnapshot(session: nil, weeklyScoped: bucket(5, "FABLE"), weeklyAll: nil).bindingWeekly,
                bucket(5, "FABLE"), "binding week: scoped only")
    expect(UsageSnapshot(session: nil, weeklyScoped: nil, weeklyAll: nil).bindingWeekly == nil,
           "binding week: no weekly bucket → nil")
}

func testMenuBarWeeklyPace() {
    let (_, now) = codexTestCalendar()
    let reset = now.addingTimeInterval(99 * 3600)   // 69h of 168h elapsed: 41.07% expected
    func week(_ percent: Int, _ resetsAt: Date?) -> Bucket { Bucket(percent: percent, resetsAt: resetsAt, label: "WEEK") }
    expectEqual(menuBarWeeklyPace(week(32, reset), now: now), UsageStatusText("9% reserve", .normal),
                "menu bar pace: under the even line is reserve")
    expectEqual(menuBarWeeklyPace(week(41, reset), now: now), UsageStatusText("on pace", .normal),
                "menu bar pace: within tolerance")
    expectEqual(menuBarWeeklyPace(week(55, reset), now: now), UsageStatusText("out in 2d8h", .warning),
                "menu bar pace: over the line says when it runs out")
    expectEqual(menuBarWeeklyPace(week(100, reset), now: now), UsageStatusText("limit hit", .critical),
                "menu bar pace: a hit limit")
    expectEqual(menuBarWeeklyPace(week(1, now.addingTimeInterval(167 * 3600)), now: now), UsageStatusText("–", .normal),
                "menu bar pace: silent in the first hour of the week")
    expectEqual(menuBarWeeklyPace(week(32, nil), now: now), UsageStatusText("–", .normal),
                "menu bar pace: unknown reset")
    expectEqual(menuBarWeeklyPace(nil, now: now), UsageStatusText("–", .normal), "menu bar pace: no bucket")
}

func testWeeklyOnlyCard() {
    let (cal, _) = codexTestCalendar()
    let now = parseResetDate("2026-12-04T15:59:00+00:00")!
    let en = Locale(identifier: "en_US")
    guard let snap = UsageSnapshot.parse(Data(weeklyOnlyFixture.utf8)) else {
        expect(false, "weekly-only card: fixture should parse")
        return
    }
    func card(_ s: UsageSnapshot) -> UsageCard {
        claudeUsageCard(snapshot: s, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)
    }
    func breakdowns(_ c: UsageCard) -> [UsageBreakdown] {
        c.blocks.compactMap { if case .breakdown(let b) = $0 { return b } else { return nil } }
    }
    let weekly = card(snap)
    let m = meters(weekly)
    expectEqual(m.map(\.title), ["Weekly", "Weekly"], "weekly-only card: no Session meter")
    expectEqual(m.map { $0.subtitle ?? "" }, ["all models", "Fable only"], "weekly-only card: weekly subtitles")
    expectEqual(m.first?.valueText, "32% used", "weekly-only card: all-models value")
    // 68.98h of 168h elapsed: 41.06% expected against 32% used.
    expectEqual(m.first?.status, UsageStatusText("9% in reserve", .normal), "weekly-only card: weekly pace verdict")
    expectEqual(breakdowns(weekly), [UsageBreakdown(title: "This week by product", subtitle: "share of usage",
                                                    rows: [UsageBreakdownRow(name: "Claude Code", fraction: 1.0, value: "100%")])],
                "weekly-only card: product breakdown without the 0% rows")

    let idle = UsageSnapshot(session: snap.session, weeklyScoped: snap.weeklyScoped, weeklyAll: snap.weeklyAll,
                             spend: snap.spend, weekByProduct: snap.weekByProduct.map { WeekShare(name: $0.name, percent: 0) })
    expect(breakdowns(card(idle)).isEmpty, "weekly-only card: nothing used this week → no breakdown")

    let session = card(UsageSnapshot.parse(Data(fullLiveFixture.utf8))!)
    expectEqual(meters(session).first?.title, "Session", "weekly-only card: a session-limited plan keeps Session")
    expect(breakdowns(session).isEmpty, "weekly-only card: no breakdown in the response → no block")
}

// MARK: - Working days

func testWorkingDays() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    cal.locale = Locale(identifier: "en_US")
    cal.firstWeekday = 1
    func at(_ day: Int, _ hour: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }
    let reset = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, second: 1))!   // 00:00:01 UTC, like ChatGPT

    // Dec 2026 starts on a Tuesday: 23 weekdays.
    let plain = WorkingSchedule(year: 2026, month: 12)
    expectEqual(plain.workingDayCount(calendar: cal), 23, "working days: all weekdays by default")
    expectEqual(plain.daysInMonth(calendar: cal), 31, "working days: days in month")
    expectEqual(plain.weekColumn(of: 1, calendar: cal), 2, "working days: Tuesday is the third column of a Sunday-first week")
    expect(!plain.isWorking(5, calendar: cal) && plain.isWorking(7, calendar: cal), "working days: Saturday off, Monday on")
    // PTO Dec 24–31 is six weekdays; a weekend day worked adds one.
    let pto = WorkingSchedule(year: 2026, month: 12, toggled: [24, 25, 28, 29, 30, 31])
    expectEqual(pto.workingDayCount(calendar: cal), 17, "working days: PTO removes its weekdays")
    expectEqual(WorkingSchedule(year: 2026, month: 12, toggled: [5]).workingDayCount(calendar: cal), 24,
                "working days: a worked Saturday adds a day")

    // Elapsed: Dec 1–4 and 7 done, half of Tue Dec 8.
    expect(abs(plain.workingDaysElapsed(at: at(8, 12), calendar: cal) - 5.5) < 1e-9, "elapsed: finished days plus half of today")
    // Weekends add nothing: Saturday noon is the same as Friday night.
    expect(abs(plain.workingDaysElapsed(at: at(5, 12), calendar: cal) - 4) < 1e-9, "elapsed: weekend does not advance pace")

    // Pace over the whole month: 5.5 of 23.
    let pace = workingDayPace(usedPercent: 0, schedule: plain, resetsAt: reset, now: at(8, 12), calendar: cal)
    expect(abs((pace?.expectedPercent ?? 0) - 5.5 / 23 * 100) < 1e-9, "pace: expected percent is working-day share")
    // 40% used after 5.5 days → 7.27%/day, 8.25 more days: 0.5 today, Dec 9–11, 14–17, and 0.75 of Dec 18.
    let hot = workingDayPace(usedPercent: 40, schedule: plain, resetsAt: reset, now: at(8, 12), calendar: cal)
    expectEqual(hot?.runsOutAt, at(18, 18), "pace: run-out skips the weekend")
    // The same burn with Dec 14–15 off lands two working days later.
    let off = WorkingSchedule(year: 2026, month: 12, toggled: [14, 15])
    expectEqual(workingDayPace(usedPercent: 40, schedule: off, resetsAt: reset, now: at(8, 12), calendar: cal)?.runsOutAt,
                at(22, 18), "pace: run-out skips days off")
    // Mid-month days off: Dec 10–11 off, now Dec 15 00:00 → Dec 1–4, 7–9, 14 worked = 8 of 21.
    let mid = WorkingSchedule(year: 2026, month: 12, toggled: [10, 11])
    expect(abs((workingDayPace(usedPercent: 0, schedule: mid, resetsAt: reset, now: at(15), calendar: cal)?.expectedPercent ?? 0)
               - 8.0 / 21 * 100) < 1e-9, "pace: a mid-month day off moves today's expected usage")
    // Too early (under 3% of working days) hides the projection; past the reset gives none.
    expect(workingDayPace(usedPercent: 5, schedule: plain, resetsAt: reset, now: at(1, 6), calendar: cal)?.projectedPercent == nil,
           "pace: no projection in the first hours")
    expect(workingDayPace(usedPercent: 5, schedule: plain, resetsAt: reset, now: reset, calendar: cal) == nil, "pace: none after the reset")
    let none = WorkingSchedule(year: 2026, month: 12, toggled: Set(1...31).subtracting([5, 6, 12, 13, 19, 20, 26, 27]))
    expectEqual(none.workingDayCount(calendar: cal), 0, "working days: every day off")
    expect(workingDayPace(usedPercent: 5, schedule: none, resetsAt: reset, now: at(8), calendar: cal) == nil,
           "pace: no working days means no pace")

    // Local day vs UTC reset: in Los Angeles the Jan 1 00:00 UTC reset falls at 16:00 on
    // Dec 31, so the last working day is only 16 hours long and nothing may run out after it.
    var la = Calendar(identifier: .gregorian)
    la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let laNoon = la.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
    let edge = WorkingSchedule(year: 2026, month: 12, toggled: [])
    let laPace = workingDayPace(usedPercent: 99.5, schedule: edge, resetsAt: reset, now: laNoon, calendar: la)
    expect(laPace?.runsOutAt != nil, "pace: 99.5% used four hours before the reset still projects a run-out")
    expect(laPace?.runsOutAt.map { $0 < reset } ?? false, "pace: a run-out never lands after the reset (local day cut by the UTC reset)")
    // Window is Nov 30 16:00 → Dec 31 16:00 local: 8h of Mon Nov 30 + 22 working days + 16h of Dec 31.
    let laWindow = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!..<reset
    expect(abs(edge.workingDays(in: laWindow, calendar: la) - (8.0 / 24 + 22 + 16.0 / 24)) < 1e-4,
           "working days: both partial local edge days count their share of the window")

    // East of UTC the window ends on the local 1st of next month: in Tokyo the reset is Fri
    // Jan 1 09:00:01, so those 9 hours still count and the month is not "done" at midnight.
    var tokyo = Calendar(identifier: .gregorian)
    tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    let tokyoWindow = utcCalendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!..<reset
    // Dec 1 is cut to 15h (09:00 → 24:00), Dec 2–31 has 22 weekdays, Jan 1 adds 9h.
    let tokyoTotal = edge.workingDays(in: tokyoWindow, calendar: tokyo)
    expect(abs(tokyoTotal - (15.0 / 24 + 22 + 9.0 / 24)) < 1e-4, "working days: the local 1st of next month counts its share east of UTC")
    let tokyoNewYear = tokyo.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 3))!
    let tokyoPace = workingDayPace(usedPercent: 50, schedule: edge, resetsAt: reset, now: tokyoNewYear, calendar: tokyo)
    expect((tokyoPace?.elapsedFraction ?? 1) < 1, "pace: hours before a Tokyo reset on Jan 1 are not counted as elapsed")

    // A burn that exactly fills the rest of a working day runs out at that day's end.
    expectEqual(plain.date(afterWorkingDays: 1, from: at(31), calendar: cal), at(31) + 86400,
                "date: an exact fit ends at the day's end, not nil or the next working day")

    // Settings: disabled by default, month taken from the reset, toggles round-trip.
    expect(WorkingDaysSettings.disabled.schedule(budgetResetsAt: reset) == nil, "settings: off by default")
    var settings = WorkingDaysSettings(enabled: true)
    expectEqual(settings.schedule(budgetResetsAt: reset)?.month, 12, "settings: a Jan 1 reset closes December")
    expectEqual(settings.schedule(budgetResetsAt: reset)?.year, 2026, "settings: and its year")
    expect(settings.schedule(budgetResetsAt: at(15)) == nil, "settings: a mid-month reset is not a calendar month")
    expect(settings.schedule(budgetResetsAt: nil) == nil, "settings: unknown reset")
    settings = settings.toggling(day: 24, year: 2026, month: 12)
    expectEqual(settings.toggled(year: 2026, month: 12), [24], "settings: toggle adds the day")
    expectEqual(settings.toggling(day: 24, year: 2026, month: 12).toggledByMonth.isEmpty, true, "settings: toggling back clears the month")
    expectEqual(settings.resetting(year: 2026, month: 12).toggledByMonth.isEmpty, true, "settings: reset to weekdays")
    let many = WorkingDaysSettings(enabled: true, toggledByMonth: ["2026-09": [1], "2026-11": [2], "2026-12": [3], "2027-01": [4]])
    expectEqual(Set(many.pruned(keepingFromYear: 2026, month: 12).toggledByMonth.keys), ["2026-11", "2026-12", "2027-01"],
                "settings: keeps last month and later")
    expectEqual(Set(many.pruned(keepingFromYear: 2027, month: 1).toggledByMonth.keys), ["2026-12", "2027-01"],
                "settings: pruning crosses the year")
    expectEqual(WorkingDaysSettings.budgetMonth(containing: reset).month, 1, "settings: the grid month is the UTC budget month")
}

func testWorkingDaysCards() {
    let (cal, now) = codexTestCalendar()   // Wed 2026-08-26 14:00 Denver; Aug 2026 has 21 weekdays
    let en = Locale(identifier: "en_US")
    let snap = UsageSnapshot.parse(usageBasedFixture.data(using: .utf8)!)
    func spendPace(_ days: WorkingDaysSettings) -> Double? {
        meters(claudeUsageCard(snapshot: snap, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                               workingDays: days)).first?.paceMarkerPercent
    }
    // Off: the calendar-month pace, as before (620 of 744 UTC hours).
    expect(abs((spendPace(.disabled) ?? 0) - 620.0 / 744.0 * 100) < 1e-6, "working-days card: disabled keeps calendar pace")
    // On: the UTC window opens at 18:00 on Fri Jul 31 Denver time (6h, 0.25 of a day), then 17
    // finished weekdays plus 14/24 of today. It closes at 18:00 on Mon Aug 31, so that last day
    // counts 18/24 and the window holds 0.25 + 20.75 = 21 working days.
    let elapsed = 0.25 + 17.0 + 14.0 / 24.0
    expect(abs((spendPace(WorkingDaysSettings(enabled: true)) ?? 0) - elapsed / 21 * 100) < 1e-6,
           "working-days card: Claude spend paces by working days")
    // Aug 27, 28 and 31 off: 18.25 working days, so the same elapsed time is further along.
    let trimmed = WorkingDaysSettings(enabled: true, toggledByMonth: ["2026-08": [27, 28, 31]])
    expect(abs((spendPace(trimmed) ?? 0) - elapsed / 18.25 * 100) < 1e-6, "working-days card: days off shrink the month")

    // Codex credits: a calendar-month reset follows the same setting, any other reset ignores it.
    func creditPace(resetsAt: Date, _ days: WorkingDaysSettings) -> Double? {
        let plan = CodexPlanUsage(limitAmount: 4300, usedAmount: 100, remainingAmount: 4200, usedPercent: 2,
                                  resetsAt: resetsAt, reached: false)
        return meters(codexUsageCard(summary: nil, scanFailed: false, plan: plan, budget: 100,
                                     updatedAt: now, now: now, calendar: cal, locale: en, workingDays: days))
            .first { $0.title == "Monthly credits" }?.paceMarkerPercent
    }
    let monthEnd = Date(timeIntervalSince1970: 1788220801)   // 2026-09-01T00:00:01Z, as ChatGPT reports it
    expect(abs((creditPace(resetsAt: monthEnd, trimmed) ?? 0) - elapsed / 18.25 * 100) < 1e-6, "working-days card: Codex credits use it too")
    let midMonth = cal.date(byAdding: .day, value: 5, to: now)!
    expectEqual(creditPace(resetsAt: midMonth, trimmed), creditPace(resetsAt: midMonth, .disabled),
                "working-days card: a non-calendar reset is unchanged")
}

/// ChatGPT group-based spend controls report dollars: `"unit":"usd"` on the limit.
func testCodexUsdLimit() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let body = #"{"plan_type":"ent26","spend_control":{"reached":false,"individual_limit":{"source":"group_based_spend_controls","unit":"usd","limit":"1000.02","used":"1.4616199731826782","remaining":"998.5583800268173","used_percent":0,"remaining_percent":100,"reset_after_seconds":2418046,"reset_at":1798761600}}}"#
    let plan = CodexPlanUsage.parse(Data(body.utf8))
    expectEqual(plan?.unit, .usd, "codex usd: the unit field is read")
    expectEqual(plan?.formatAmount(plan?.usedAmount ?? 0, locale: en), "$1.46", "codex usd: exact dollars in the dropdown")
    expectEqual(plan?.formatAmount(1000.02, locale: en, whole: true), "$1000", "codex usd: whole dollars, no grouping, in the menu bar")
    let card = meters(codexUsageCard(summary: nil, scanFailed: false, plan: plan, budget: 100,
                                     updatedAt: now, now: now, calendar: cal, locale: en)).first
    expectEqual(card?.title, "Monthly spend", "codex usd: the meter says spend, not credits")
    // Same layout as Claude's "Monthly spend" meter: remaining beside the title, used of limit.
    expectEqual(card?.subtitle, "$998.56 remaining", "codex usd: remaining in dollars")
    expectEqual(card?.valueText, "$1.46 of $1,000.02", "codex usd: used of limit in dollars")
    // The Codex client's unit set: absent and "credit" are credits; anything else is not labelled.
    func unitBody(_ unit: String?) -> Data {
        let u = unit.map { #""unit":"\#($0)","# } ?? ""
        return Data(#"{"spend_control":{"reached":false,"individual_limit":{\#(u)"limit":"4300","used":"100","remaining":"4200","used_percent":2,"reset_at":1788220801}}}"#.utf8)
    }
    let creditsPlan = CodexPlanUsage.parse(unitBody(nil))
    expectEqual(creditsPlan?.unit, .credits, "codex unit: absent means credits")
    expectEqual(CodexPlanUsage.parse(unitBody("credit"))?.unit, .credits, "codex unit: \"credit\" means credits")
    // Unknown unit: the limit is kept (gauge, pace, reached) and amounts show as plain numbers.
    let eur = CodexPlanUsage.parse(unitBody("eur"))
    expectEqual(eur?.unit, .unrecognized, "codex unit: an unknown unit is kept, unlabelled")
    expectEqual(eur?.formatAmount(1234.5, locale: en), "1,234.5", "codex unit: unknown unit shows a plain number")
    expectEqual(eur?.formatAmount(1234.5, locale: en, whole: true), "1235", "codex unit: unknown unit, whole")
    let numeric = CodexPlanUsage.parse(Data(#"{"spend_control":{"reached":true,"individual_limit":{"unit":5,"limit":"10","used":"4","remaining":"6","used_percent":40,"reset_at":1788220801}}}"#.utf8))
    expect(numeric?.unit == .unrecognized && numeric?.reached == true, "codex unit: a non-string unit is unknown, not credits, and reached survives")
    let nullUnit = CodexPlanUsage.parse(Data(#"{"spend_control":{"reached":false,"individual_limit":{"unit":null,"limit":"10","used":"4","remaining":"6","used_percent":40,"reset_at":1788220801}}}"#.utf8))
    expectEqual(nullUnit?.unit, .credits, "codex unit: null unit means credits")
    let eurCard = meters(codexUsageCard(summary: nil, scanFailed: false, plan: eur, budget: 100,
                                        updatedAt: now, now: now, calendar: cal, locale: en)).first
    expectEqual(eurCard?.title, "Monthly limit", "codex unit: unknown unit title")
    expectEqual(eurCard?.subtitle, "100 / 4,300", "codex unit: unknown unit subtitle is X / Y")
    expectEqual(CodexPlanUsage.parse(unitBody("USD"))?.unit, .usd, "codex unit: unit match is case-insensitive")
    expectEqual(CodexPlanUsage.parse(unitBody("Credit"))?.unit, .credits, "codex unit: \"Credit\" means credits")
    expectEqual(CodexPlanUsage.parse(unitBody(""))?.unit, .credits, "codex unit: empty unit means credits")
    // "nan"/"inf" parse as Doubles, and a value past Int.max would trap the menu bar's Int
    // conversions: reject both.
    for bad in ["nan", "inf", "-inf", "1e30"] {
        let limitBad = #"{"spend_control":{"individual_limit":{"limit":"\#(bad)","used":"1"}}}"#
        let usedBad = #"{"spend_control":{"individual_limit":{"limit":"10","used":"\#(bad)"}}}"#
        expect(CodexPlanUsage.parse(Data(limitBad.utf8)) == nil, "codex parse: limit \(bad) is rejected")
        expect(CodexPlanUsage.parse(Data(usedBad.utf8)) == nil, "codex parse: used \(bad) is rejected")
        let remainingBad = #"{"spend_control":{"individual_limit":{"limit":"10","used":"4","remaining":"\#(bad)"}}}"#
        expectEqual(CodexPlanUsage.parse(Data(remainingBad.utf8))?.remainingAmount, 6,
                    "codex parse: remaining \(bad) falls back to limit - used")
    }
    // No unit field: still credits, as before.
    let legacy = CodexPlanUsage(limitAmount: 4300, usedAmount: 100, remainingAmount: 4200, usedPercent: 2,
                                resetsAt: nil, reached: false)
    expectEqual(legacy.unit, .credits, "codex credits: no unit means credits")
    expectEqual(creditsPlan?.formatAmount(4300, locale: en), "4,300", "codex credits: grouped whole number")
    expectEqual(legacy.formatAmount(4300.4, whole: true), "4300", "codex credits: whole, no grouping")
    // formatAmount edge cases (dollars).
    expectEqual(plan?.formatAmount(0.4, locale: en, whole: true), "$0", "codex usd: whole rounds down")
    expectEqual(plan?.formatAmount(999.5, locale: en, whole: true), "$1000", "codex usd: whole rounds up")
    expectEqual(plan?.formatAmount(0, locale: en), "$0.00", "codex usd: zero")
    expectEqual(plan?.formatAmount(1_234_567.891, locale: en), "$1,234,567.89", "codex usd: grouped cents")
    expectEqual(plan?.formatAmount(1_234_567.891, locale: en, whole: true), "$1234568", "codex usd: whole ungrouped")
    expectEqual(plan?.formatAmount(.nan, locale: en), "–", "codex usd: NaN renders as a dash")
    expectEqual(plan?.formatAmount(.infinity, locale: en, whole: true), "–", "codex usd: inf renders as a dash")
    expectEqual(legacy.formatAmount(.nan), "–", "codex credits: NaN renders as a dash")
    expectEqual(legacy.formatAmount(.infinity, whole: true), "–", "codex credits: inf renders as a dash")
    // U+00A0 before the symbol: de_DE puts a no-break space between amount and currency.
    expectEqual(plan?.formatAmount(1.46, locale: Locale(identifier: "de_DE")), "1,46\u{00A0}$",
                "codex usd: de_DE locale formatting")
}

func testCodexUsageCard() {
    let (cal, now) = codexTestCalendar()   // 2026-08-26 14:00 Denver
    let en = Locale(identifier: "en_US")
    func summary(inputTokens: Int) -> CodexSummary {
        aggregateCodexUsage(turnsBySession: ["a.jsonl": [
            CodexTurn(timestamp: now.addingTimeInterval(-3600), inputTokens: inputTokens, cachedInputTokens: 0,
                      outputTokens: 0, totalTokens: inputTokens, model: "gpt-5.6-sol")]],
            priceBook: fixturePriceBook(), now: now, calendar: cal)
    }
    func has(_ card: UsageCard, _ match: (UsageCardBlock) -> Bool) -> Bool { card.blocks.contains(where: match) }
    let light = summary(inputTokens: 1_000_000)
    let reset = cal.date(byAdding: .day, value: 5, to: now)!

    // 4,279 of 4,300 rounds to 100% but is not reached: pace works from the exact ratio.
    let nearly = CodexPlanUsage(limitAmount: 4300, usedAmount: 4279, remainingAmount: 21, usedPercent: 100,
                                resetsAt: reset, reached: false, planType: "business")
    let card = codexUsageCard(summary: light, scanFailed: false, plan: nearly, budget: 100,
                              updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(card.badge, "Business", "codex card: plan badge")
    guard let credits = meters(card).first else {
        expect(false, "codex card: credits meter present")
        return
    }
    expectEqual(credits.title, "Monthly credits", "codex card: credits meter leads")
    expectEqual(credits.subtitle, "4,279 / 4,300", "codex card: exact credits beside the title")
    expectEqual(credits.severity, .critical, "codex card: 100% is critical")
    expect(credits.status?.text.hasPrefix("Runs out in") == true,
           "codex card: 99.5% used projects a run-out instead of claiming the limit is hit, got \(credits.status?.text ?? "nil")")
    expect(has(card) { if case .stats = $0 { return true }; return false }, "codex card: cost tiles")
    expect(has(card) { if case .dailyChart = $0 { return true }; return false }, "codex card: daily chart")
    expect(has(card) { if case .breakdown = $0 { return true }; return false }, "codex card: top models")

    let reached = CodexPlanUsage(limitAmount: 4300, usedAmount: 4300, remainingAmount: 0, usedPercent: 100,
                                 resetsAt: reset, reached: true)
    let blocked = codexUsageCard(summary: light, scanFailed: false, plan: reached,
                                 budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(meters(blocked).first?.status, UsageStatusText("Limit reached", .critical),
                "codex card: a reached spend control says so")

    // No spend control: the personal budget, labelled as a target.
    let budget = codexUsageCard(summary: light, scanFailed: false, plan: nil,
                                budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(meters(budget).first?.title, "Monthly budget", "codex card: budget meter without a limit")
    expectEqual(meters(budget).first?.subtitle, "personal target", "codex card: budget says it is not a provider cap")
    // 50M sol input tokens, each request above the 272K tier ($10/M) = $500 against a $150 target.
    let over = codexUsageCard(summary: summary(inputTokens: 50_000_000), scanFailed: false, plan: nil,
                              budget: 150, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(meters(over).first?.status?.text, "$350 over budget", "codex card: overshoot in whole dollars")

    let failed = codexUsageCard(summary: nil, scanFailed: true, plan: nil,
                                budget: 100, updatedAt: now, now: now)
    expect(!failed.blocks.contains(.note("Sign in with the Codex CLI to show your monthly limit")),
           "codex card: the sign-in explanation moved to the Issues section")
    expect(has(failed) { if case .callout(let c) = $0 { return c.text == "Codex usage unavailable" }; return false },
           "codex card: scan failure callout")

    // Pricing states. Token counts always show; dollar figures only when they are real.
    func stats(_ card: UsageCard) -> [UsageStat] {
        for b in card.blocks { if case .stats(let s) = b { return s } }
        return []
    }
    func notes(_ card: UsageCard) -> [String] {
        card.blocks.compactMap { if case .note(let n) = $0 { return n }; return nil }
    }
    let mysteryTurn = CodexTurn(timestamp: now.addingTimeInterval(-60), inputTokens: 1_000, cachedInputTokens: 0,
                                outputTokens: 0, totalTokens: 1_000, model: "codex-auto-review")
    let solTurn = CodexTurn(timestamp: now.addingTimeInterval(-3600), inputTokens: 1_000_000, cachedInputTokens: 0,
                            outputTokens: 0, totalTokens: 1_000_000, model: "gpt-5.6-sol")
    let lowerBound = aggregateCodexUsage(turnsBySession: ["a.jsonl": [solTurn, mysteryTurn]],
                                         priceBook: fixturePriceBook(), now: now, calendar: cal)
    let lbCard = codexUsageCard(summary: lowerBound, scanFailed: false, plan: nil,
                                budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(stats(lbCard).first?.value, "≥$10.0", "codex card: a total with an unpriced model is a lower bound")
    expect(notes(lbCard).contains("1 model has no known price"), "codex card: singular unpriced-model note")
    expectEqual(meters(lbCard).first?.valueText, "≥$10.0 of $100", "codex card: the budget meter shows the lower bound too")
    let twoUnpriced = aggregateCodexUsage(
        turnsBySession: ["a.jsonl": [solTurn, mysteryTurn,
            CodexTurn(timestamp: now.addingTimeInterval(-30), inputTokens: 1, cachedInputTokens: 0,
                      outputTokens: 0, totalTokens: 1, model: "other-unknown")]],
        priceBook: fixturePriceBook(), now: now, calendar: cal)
    let twoCard = codexUsageCard(summary: twoUnpriced, scanFailed: false, plan: nil,
                                 budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expect(notes(twoCard).contains("2 models have no known price"), "codex card: plural unpriced-model note")
    let exactCard = codexUsageCard(summary: light, scanFailed: false, plan: nil,
                                   budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(stats(exactCard).first?.value, "$10.0", "codex card: fully priced totals have no ≥")
    expect(!notes(exactCard).contains { $0.contains("no known price") }, "codex card: no unpriced note when all priced")

    let unpriced = aggregateCodexUsage(turnsBySession: ["a.jsonl": [solTurn]], priceBook: nil, now: now, calendar: cal)
    for (status, text) in [(PricingStatus.loading, "Loading prices…"), (.unavailable, "Pricing unavailable")] {
        let c = codexUsageCard(summary: unpriced, scanFailed: false, plan: nil,
                               budget: 100, updatedAt: now, now: now, calendar: cal, locale: en, pricing: status)
        expect(notes(c).contains(text), "codex card: \(text) note")
        expectEqual(stats(c).first?.value, "–", "codex card: \(text) leaves no invented dollar figure")
        expectEqual(stats(c).first?.detail, "1M tokens", "codex card: \(text) still shows token counts")
        expect(!has(c) { if case .dailyChart = $0 { return true }; return false }, "codex card: no cost chart without prices")
        expect(meters(c).isEmpty, "codex card: no budget meter without prices")
    }
}

/// Plus/Pro: wham/usage reports the 5-hour and weekly windows; the session logs hold the
/// values from this Mac's last Codex turn and go stale once the account is used elsewhere.
func testCodexAccountLimits() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    // Real Plus response shape (2026-12-13), ids removed.
    let plusBody = Data(#"""
    {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
      "primary_window":{"used_percent":32,"limit_window_seconds":18000,"reset_after_seconds":1340,"reset_at":1797225082},
      "secondary_window":{"used_percent":15,"limit_window_seconds":604800,"reset_after_seconds":432762,"reset_at":1797656504}},
     "code_review_rate_limit":null,"additional_rate_limits":null,
     "credits":{"has_credits":false,"unlimited":false,"overage_limit_reached":false,"balance":"0"},
     "spend_control":{"reached":false,"individual_limit":null},"rate_limit_reached_type":null}
    """#.utf8)
    guard let plus = CodexLimitStatus.parse(whamUsage: plusBody) else {
        expect(false, "account limits: Plus body parses")
        return
    }
    expectEqual(plus.primaryUsedPercent, 32, "account limits: 5-hour used_percent")
    expectEqual(plus.primaryResetsAt, Date(timeIntervalSince1970: 1797225082), "account limits: 5-hour reset_at")
    expectEqual(plus.secondaryUsedPercent, 15, "account limits: weekly used_percent")
    expectEqual(plus.secondaryResetsAt, Date(timeIntervalSince1970: 1797656504), "account limits: weekly reset_at")
    expectEqual(plus.planType, "plus", "account limits: plan_type")
    expectEqual(plus.hasCredits, false, "account limits: has_credits")
    expect(!plus.isLimited, "account limits: no add-on credits on Plus with windows left is not a block")
    expect(CodexPlanUsage.parse(plusBody) == nil, "account limits: Plus has no spend control")

    let business = CodexLimitStatus.parse(whamUsage: Data(#"{"plan_type":"business","rate_limit":null,"credits":{"has_credits":true}}"#.utf8))
    expect(business?.primaryUsedPercent == nil && business?.secondaryUsedPercent == nil,
           "account limits: null rate_limit leaves both windows empty")
    expect(CodexLimitStatus.parse(whamUsage: Data("not json".utf8)) == nil, "account limits: non-JSON body → nil")
    expect(CodexLimitStatus.parse(whamUsage: Data(#"{"error":{"message":"x"}}"#.utf8)) == nil,
           "account limits: a body without plan_type is not a usage response")

    // The newest local log, from a turn long before: 3% / 4%, 5-hour window already reset.
    let stale = CodexLimitStatus(planType: "plus", hasCredits: false, creditBalance: nil,
                                 spendControlReached: nil, rateLimitReachedType: nil,
                                 primaryUsedPercent: 3, primaryResetsAt: now.addingTimeInterval(-3600),
                                 secondaryUsedPercent: 4, secondaryResetsAt: now.addingTimeInterval(86_400 * 5))
    let summary = aggregateCodexUsage(turnsBySession: ["a.jsonl": [
        CodexTurn(timestamp: now.addingTimeInterval(-86_400), inputTokens: 1000, cachedInputTokens: 0,
                  outputTokens: 0, totalTokens: 1000, model: "gpt-5.6-sol")]],
        limitStatus: stale, now: now, calendar: cal)
    func callouts(_ card: UsageCard) -> [UsageCallout] {
        card.blocks.compactMap { if case .callout(let c) = $0 { return c }; return nil }
    }

    let live = codexUsageCard(summary: summary, scanFailed: false, plan: nil, accountLimits: plus,
                              budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(meters(live).prefix(2).map(\.fillPercent), [32, 15], "codex card: ChatGPT's windows replace the log's")
    expect(callouts(live).isEmpty, "codex card: no out-of-credits callout on Plus with windows left")

    let fallback = codexUsageCard(summary: summary, scanFailed: false, plan: nil,
                                  budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(meters(fallback).prefix(2).map(\.fillPercent), [3, 4], "codex card: log windows when the fetch failed")
    expect(callouts(fallback).isEmpty, "codex card: log has_credits false beside windows is not a block either")

    // A credit-only plan (no windows) that ran out is still blocked, and says who reported it.
    let outOfCredits = CodexLimitStatus(planType: "business", hasCredits: false, creditBalance: nil,
                                        spendControlReached: nil, rateLimitReachedType: nil, primaryUsedPercent: nil)
    let blocked = codexUsageCard(summary: summary, scanFailed: false, plan: nil, accountLimits: outOfCredits,
                                 budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(callouts(blocked).first, UsageCallout(text: "Out of credits", detail: "Reported by ChatGPT", severity: .critical),
                "codex card: out of credits without windows is a block")
}

func testCodexLimitShapes() {
    let (cal, now) = codexTestCalendar()
    func wham(_ rateLimit: String, extra: String = "") -> CodexLimitStatus {
        let body = #"{"plan_type":"plus","rate_limit":\#(rateLimit)\#(extra)}"#
        return CodexLimitStatus.parse(whamUsage: Data(body.utf8))!
    }
    func callout(_ limits: CodexLimitStatus) -> String? {
        let card = codexUsageCard(summary: nil, scanFailed: false, plan: nil, accountLimits: limits,
                                  budget: 100, updatedAt: now, now: now, calendar: cal)
        return card.blocks.compactMap { if case .callout(let c) = $0 { return c.text }; return nil }.first
    }
    let open = #"{"limit_reached":false,"primary_window":{"used_percent":10,"limit_window_seconds":18000}}"#

    let kinds = [
        ("rate_limit_reached", "Rate limit reached"),
        ("workspace_owner_credits_depleted", "Workspace out of credits"),
        ("workspace_member_credits_depleted", "Workspace out of credits"),
        ("workspace_owner_usage_limit_reached", "Workspace usage limit reached"),
        ("workspace_member_usage_limit_reached", "Workspace usage limit reached"),
    ]
    for (kind, text) in kinds {
        let status = wham(open, extra: #","rate_limit_reached_type":{"type":"\#(kind)"}"#)
        expectEqual(status.rateLimitReachedType, kind, "reached kind: \(kind) read from the object")
        expectEqual(callout(status), text, "reached kind: \(kind) has readable text")
    }
    let unknown = wham(open, extra: #","rate_limit_reached_type":{"type":"unknown"}"#)
    expect(!unknown.isLimited && callout(unknown) == nil, "reached kind: unknown is ignored")
    let flagOnly = wham(#"{"limit_reached":true,"primary_window":{"used_percent":100,"limit_window_seconds":18000}}"#)
    expectEqual(callout(flagOnly), "Rate limit reached", "reached kind: limit_reached without a kind")

    let weeklyOnly = wham(#"{"primary_window":{"used_percent":40,"limit_window_seconds":604800,"reset_at":1797656504},"secondary_window":null}"#)
    expect(weeklyOnly.sessionBucket == nil, "windows: a weekly-only primary is not the 5-hour window")
    expectEqual(weeklyOnly.weeklyBucket?.percent, 40, "windows: a weekly-only primary is the weekly window")
    expectEqual(weeklyOnly.secondaryResetsAt, Date(timeIntervalSince1970: 1797656504), "windows: its reset moves with it")

    let swapped = wham(#"{"primary_window":{"used_percent":40,"limit_window_seconds":604800},"secondary_window":{"used_percent":7,"limit_window_seconds":18000}}"#)
    expectEqual([swapped.primaryUsedPercent, swapped.secondaryUsedPercent], [7, 40], "windows: swapped by length")
    let noLength = wham(#"{"primary_window":{"used_percent":1},"secondary_window":{"used_percent":2}}"#)
    expectEqual([noLength.primaryUsedPercent, noLength.secondaryUsedPercent], [1, 2], "windows: no length keeps the slot")
    let otherLength = wham(#"{"primary_window":{"used_percent":1,"limit_window_seconds":86400},"secondary_window":{"used_percent":2,"limit_window_seconds":2592000}}"#)
    expectEqual([otherLength.primaryUsedPercent, otherLength.secondaryUsedPercent], [1, 2], "windows: other lengths keep the slot")

    let logged = parseCodexLimitStatus("""
    {"timestamp":"2026-08-26T19:34:25.107Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":40,"window_minutes":10080},"secondary":null,"rate_limit_reached_type":"unknown"}}}
    """)
    expect(logged?.primaryUsedPercent == nil && logged?.secondaryUsedPercent == 40, "windows: the logs' window_minutes")
    expect(logged?.isLimited == false, "reached kind: unknown is ignored in the logs too")

    let unlimited = #","credits":{"has_credits":false,"unlimited":true}"#
    let business = wham("null", extra: unlimited)
    expect(!business.isLimited && callout(business) == nil, "credits: unlimited is never out of credits")
}

// MARK: - Run all tests

// MARK: - Issues

func testIssueCenterDebounce() {
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    var c = IssueCenter()
    func network(_ at: Date) {
        c.reportFailure(.claudeUsage, transient: true, severity: .error, title: "Network error", detail: nil, now: at)
    }
    network(t)
    expect(c.issues.isEmpty && c.worst == nil, "issues: the first transient failure raises nothing")
    network(t.addingTimeInterval(300))
    expectEqual(c.issues.count, 1, "issues: the second consecutive transient failure raises")
    expectEqual(c.issues.first?.since, t.addingTimeInterval(300), "issues: since is when it was raised")
    network(t.addingTimeInterval(600))
    expectEqual(c.issues.first?.since, t.addingTimeInterval(300), "issues: a continuing failure keeps its since")
    c.reportSuccess(.claudeUsage)
    expect(c.issues.isEmpty, "issues: success clears")
    network(t.addingTimeInterval(900))
    expect(c.issues.isEmpty, "issues: success resets the count, so one new failure stays silent")

    c.reportFailure(.codexLimit, transient: false, severity: .error, title: "Sign-in expired", detail: "Run codex",
                    now: t)
    expectEqual(c.issues.map(\.title), ["Sign-in expired"], "issues: a non-transient failure raises at once")
    expectEqual(c.worst, .error, "issues: worst reflects the raised severity")

    // Sources are independent: one source's failures do not count toward another's.
    var d = IssueCenter()
    d.reportFailure(.codexScan, transient: true, severity: .warning, title: "a", detail: nil, now: t)
    d.reportFailure(.codexLimit, transient: true, severity: .warning, title: "b", detail: nil, now: t)
    expect(d.issues.isEmpty, "issues: failure counts are per source")
    d.reportSuccess(.claudeScan)
    expect(d.issues.isEmpty, "issues: success for an idle source is a no-op")

    var e = IssueCenter()
    expect(!e.isDebouncing(.codexLimit), "issues: no failure, nothing to debounce")
    e.reportFailure(.codexLimit, transient: true, severity: .warning, title: "a", detail: nil, now: t)
    expect(e.isDebouncing(.codexLimit) && !e.isDebouncing(.claudeUsage), "issues: one transient failure debounces its source")
    e.reportFailure(.codexLimit, transient: true, severity: .warning, title: "a", detail: nil, now: t)
    expect(!e.isDebouncing(.codexLimit), "issues: a raised issue ends the debounce")
    e.reportSuccess(.codexLimit)
    e.reportFailure(.codexLimit, transient: false, severity: .error, title: "b", detail: nil, now: t)
    expect(!e.isDebouncing(.codexLimit), "issues: a non-transient failure is never debounced")
}

func testIssueCenterOrdering() {
    let t = Date(timeIntervalSince1970: 1_800_000_000)
    var c = IssueCenter()
    c.reportFailure(.pricing, transient: false, severity: .warning, title: "old warning", detail: nil, now: t)
    c.reportFailure(.codexScan, transient: false, severity: .warning, title: "new warning", detail: nil,
                    now: t.addingTimeInterval(60))
    c.reportFailure(.claudeUsage, transient: false, severity: .error, title: "error", detail: nil,
                    now: t.addingTimeInterval(120))
    expectEqual(c.issues.map(\.title), ["error", "old warning", "new warning"],
                "issues: errors first, then oldest first within a severity")
    expectEqual(c.worst, .error, "issues: worst is the highest severity")
    c.reportSuccess(.claudeUsage)
    expectEqual(c.worst, .warning, "issues: worst drops when the error clears")
    expect(IssueSeverity.warning < IssueSeverity.error, "issues: error outranks warning")
}

func testPricingStaleness() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day = 86_400.0
    expect(pricingStaleness(fetchedAt: now.addingTimeInterval(-2 * day), now: now) == nil,
           "pricing staleness: silent at 2 days")
    expect(pricingStaleness(fetchedAt: now.addingTimeInterval(-3 * day), now: now) == nil,
           "pricing staleness: silent at exactly 3 days")
    expectEqual(pricingStaleness(fetchedAt: now.addingTimeInterval(-3 * day - 1), now: now), .warning,
                "pricing staleness: warning just past 3 days")
    expect(pricingStaleness(fetchedAt: now.addingTimeInterval(day), now: now) == nil,
           "pricing staleness: a future fetch time is not stale")
}

func testIssueCenterPricing() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let day = 86_400.0
    var c = IssueCenter()
    let net = PricingFailure(kind: .network, message: "The Internet connection appears to be offline.")
    let http503 = PricingFailure(kind: .http(503), message: "HTTP 503")
    let http404 = PricingFailure(kind: .http(404), message: "HTTP 404")
    let bad = PricingFailure(kind: .badData, message: "price file had no usable models")
    c.reportPricing(.failed(http404), fetchedAt: nil, now: now)
    expectEqual(c.issues.map(\.title), ["Pricing unavailable"], "pricing issue: no cache and a 4xx is immediate")
    expectEqual(c.worst, .error, "pricing issue: no cache is an error")
    expect(c.issues.first?.detail?.contains("HTTP 404") == true, "pricing issue: the detail shows the real reason")
    expect(c.issues.first?.detail?.contains("network connection") == false, "pricing issue: no network advice for a 4xx")
    c.reportSuccess(.pricing)
    c.reportPricing(.failed(bad), fetchedAt: nil, now: now)
    expectEqual(c.issues.count, 1, "pricing issue: a schema failure is immediate")
    c.reportSuccess(.pricing)
    c.reportPricing(.failed(net), fetchedAt: nil, now: now)
    expect(c.issues.isEmpty, "pricing issue: one network failure with no cache is debounced")
    c.reportPricing(.failed(net), fetchedAt: nil, now: now)
    expectEqual(c.issues.map(\.title), ["Pricing unavailable"], "pricing issue: a repeated network failure raises")
    expect(c.issues.first?.detail?.contains("offline") == true && c.issues.first?.detail?.contains("network connection") == true,
           "pricing issue: network errors carry the error text and the connection advice")
    c.reportSuccess(.pricing)
    c.reportPricing(.cacheWriteFailed("The file couldn't be saved"), fetchedAt: now, now: now)
    expectEqual(c.issues.map(\.title), ["Prices could not be saved"], "pricing issue: a failed cache write warns")
    expectEqual(c.worst, .warning, "pricing issue: a failed cache write is a warning")
    expect(c.issues.first?.detail?.contains("couldn't be saved") == true, "pricing issue: the cache write error text is shown")
    c.reportPricing(.fresh, fetchedAt: now, now: now)
    expect(c.issues.isEmpty, "pricing issue: a fetch that lands clears it")
    c.reportPricing(.failed(http503), fetchedAt: now.addingTimeInterval(-day), now: now)
    expect(c.issues.isEmpty, "pricing issue: a failed refresh on a 1-day-old cache is silent")
    c.reportPricing(.failed(http503), fetchedAt: now.addingTimeInterval(-4 * day), now: now)
    expect(c.issues.isEmpty, "pricing issue: a first 5xx on a stale cache is debounced")
    c.reportPricing(.failed(http503), fetchedAt: now.addingTimeInterval(-4 * day), now: now)
    expectEqual(c.issues.map(\.title), ["Prices last updated 4 days ago"], "pricing issue: stale cache warns after a repeat")
    expectEqual(c.worst, .warning, "pricing issue: stale cache is a warning")
    c.reportPricing(.notModified, fetchedAt: now, now: now)
    expect(c.issues.isEmpty, "pricing issue: a 304 clears it")
}

func testPricingRetryGate() {
    let t = priceFixtureDate
    let book = fixturePriceBook()
    expect(PricingFailure(kind: .network, message: "").isTransient, "pricing failure: network is transient")
    expect(PricingFailure(kind: .http(502), message: "").isTransient, "pricing failure: 5xx is transient")
    expect(!PricingFailure(kind: .http(404), message: "").isTransient, "pricing failure: 4xx is not transient")
    expect(!PricingFailure(kind: .badData, message: "").isTransient, "pricing failure: a bad file is not transient")
    expect(PricingFailure(kind: .network, message: "").suggestsNetworkCheck, "pricing failure: only network errors suggest a network check")
    expect(!PricingFailure(kind: .http(503), message: "").suggestsNetworkCheck, "pricing failure: 5xx does not suggest a network check")

    let stale = t.addingTimeInterval(PriceBook.maxAge + 60)
    expect(shouldAttemptPricingRefresh(book: nil, lastFailureAt: nil, now: t), "retry gate: no book downloads")
    expect(!shouldAttemptPricingRefresh(book: book, lastFailureAt: nil, now: t.addingTimeInterval(3600)), "retry gate: a fresh book does not")
    expect(shouldAttemptPricingRefresh(book: book, lastFailureAt: nil, now: stale), "retry gate: a stale book downloads")
    expect(!shouldAttemptPricingRefresh(book: book, lastFailureAt: stale.addingTimeInterval(-60), now: stale),
           "retry gate: a failure a minute ago blocks a retry")
    expect(!shouldAttemptPricingRefresh(book: nil, lastFailureAt: stale.addingTimeInterval(-3599), now: stale),
           "retry gate: just under an hour still blocks")
    expect(shouldAttemptPricingRefresh(book: nil, lastFailureAt: stale.addingTimeInterval(-3600), now: stale),
           "retry gate: an hour after the failure retries")
}

func testBudgetRemaining() {
    let complete = budgetRemaining(monthCost: 25, budget: 100, monthHasUnpriced: false)
    expectEqual(complete.remaining, 75, "budget remaining: complete spend gives a percent")
    expectEqual(complete.text, "75% left", "budget remaining: complete spend wording")
    let unknown = budgetRemaining(monthCost: 0, budget: 100, monthHasUnpriced: true)
    expect(unknown.remaining == nil, "budget remaining: unpriced usage is unknown, not 100% left")
    expectEqual(unknown.text, "–", "budget remaining: unknown shows a dash")
    expect(budgetRemaining(monthCost: 40, budget: 100, monthHasUnpriced: true).remaining == nil,
           "budget remaining: a lower-bound spend under budget is unknown")
    let over = budgetRemaining(monthCost: 130, budget: 100, monthHasUnpriced: false)
    expectEqual(over.remaining, 0, "budget remaining: over budget is empty")
    expectEqual(over.text, "$30.0 over", "budget remaining: overshoot wording")
    let overLower = budgetRemaining(monthCost: 130, budget: 100, monthHasUnpriced: true)
    expectEqual(overLower.text, "≥$30.0 over", "budget remaining: a lower-bound overshoot is prefixed")
    expectEqual(overLower.remaining, 0, "budget remaining: a lower-bound overshoot is still known")
}

func testFailureWording() {
    expect(isTransientFailure("network") && isTransientFailure("http_5xx"), "wording: network and 5xx are transient")
    expect(!isTransientFailure("http_401") && !isTransientFailure("bad_shape"),
           "wording: auth and parse failures are not transient")
    expectEqual(codexLimitFailureText("http_401").severity, .error, "wording: expired Codex sign-in is an error")
    expectEqual(codexLimitFailureText("no_token").title, "Codex not signed in", "wording: missing token")
    expectEqual(codexLimitFailureText("network").severity, .warning, "wording: Codex limit failures keep the budget meter")
    expectEqual(codexLimitFailureText("something_new").title, "Unexpected Codex limit response", "wording: unknown reasons still report")
    expectEqual(claudeScanFailureText("no_projects_dir").title, "Claude logs not found", "wording: missing Claude projects folder")
    expectEqual(claudeScanFailureText("scan_failed").title, "Claude log scan failed", "wording: other Claude scan failures")
    let partial = claudeScanFailureText("partial_read")
    expectEqual(partial.title, "Some Claude logs could not be read", "wording: partial Claude read")
    expect(partial.detail.contains("low"), "wording: partial read says estimates may be low")
    for reason in ["no_projects_dir", "partial_read", "scan_failed"] {
        expect(!claudeScanFailureText(reason).detail.contains("~/.claude"),
               "wording: \(reason) does not hard-code ~/.claude (the home directory can be overridden)")
    }
    expectEqual(codexScanFailureText("no_sessions_dir").title, "Codex logs not found", "wording: missing sessions dir")
    expectEqual(codexScanFailureText("other").title, "Codex log scan failed", "wording: unknown scan failure")
}

func testIssuesCard() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    expect(issuesCard([], now: now) == nil, "issues card: absent when there are no issues")
    let issues = [
        Issue(source: .claudeUsage, severity: .error, title: "Cookie rejected or expired",
              detail: "Paste a fresh one from claude.ai", since: now.addingTimeInterval(-7200)),
        Issue(source: .pricing, severity: .warning, title: "Prices last updated 4 days ago", detail: nil, since: now),
    ]
    guard let card = issuesCard(issues, now: now) else { return expect(false, "issues card: expected a card") }
    expect(card.provider == nil, "issues card: belongs to no provider")
    expectEqual(card.title, "2 issues", "issues card: title counts the issues")
    expectEqual(card.blocks, [
        .callout(UsageCallout(text: "Cookie rejected or expired",
                              detail: "Paste a fresh one from claude.ai", severity: .critical, age: "since 2h ago")),
        .callout(UsageCallout(text: "Prices last updated 4 days ago", detail: nil, severity: .warning)),
    ], "issues card: one callout per issue, errors critical, age beside the title")
    expectEqual(issuesCard([issues[1]], now: now)?.title, "1 issue", "issues card: singular title")
}


// MARK: - Claude log parsing, pricing and card

/// One assistant log line. `output` varies between repeats of the same message (a
/// repeat written mid-stream has a smaller count).
func claudeLine(id: String? = "msg_1", req: String? = "req_1", at: String = "2026-08-26T19:00:00.000Z",
                model: String = "claude-sonnet-x", input: Int = 10, output: Int = 5, cacheRead: Int = 0,
                flatWrite: Int = 0, split: (Int, Int)? = nil, sidechain: Bool = false) -> String {
    var usage = "\"input_tokens\":\(input),\"output_tokens\":\(output),\"cache_read_input_tokens\":\(cacheRead),"
        + "\"cache_creation_input_tokens\":\(flatWrite)"
    if let split {
        usage += ",\"cache_creation\":{\"ephemeral_5m_input_tokens\":\(split.0),\"ephemeral_1h_input_tokens\":\(split.1)}"
    }
    let msgId = id.map { "\"id\":\"\($0)\"," } ?? ""
    let reqId = req.map { ",\"requestId\":\"\($0)\"" } ?? ""
    return "{\"type\":\"assistant\",\"isSidechain\":\(sidechain),\"timestamp\":\"\(at)\"\(reqId),"
        + "\"message\":{\(msgId)\"model\":\"\(model)\",\"usage\":{\(usage)}}}"
}

func testParseClaudeLog() {
    // Same message on three lines (streaming), then a second message.
    let log = [
        claudeLine(output: 10),
        claudeLine(output: 50),
        claudeLine(output: 50),
        claudeLine(id: "msg_2", req: "req_2", at: "2026-08-26T19:05:00.000Z", input: 7, output: 3, sidechain: true),
        #"{"type":"user","timestamp":"2026-08-26T19:00:00.000Z","message":{"role":"user","content":"hi"}}"#,
        #"{"type":"assistant","timestamp":"2026-08-26T19:00:00.000Z","message":{"id":"m","model":"x"}}"#,
        claudeLine(id: "msg_z", req: "req_z", input: 0, output: 0),
        "not json",
        claudeLine(id: "msg_3", req: "req_3", at: "garbage"),
    ].joined(separator: "\n")
    let turns = parseClaudeLog(log)
    expectEqual(turns.count, 2, "claude log: repeated lines count once; lines without usage, zero usage, bad JSON and bad time are skipped")
    expectEqual(turns.first?.outputTokens, 50, "claude log: the copy with the final output count is kept")
    expectEqual(turns.last?.inputTokens, 7, "claude log: sidechain messages are included")
    expectEqual(turns.first?.key, "msg_1|req_1", "claude log: key is message id + request id")

    // A message with no ids cannot be matched, so identical lines are all kept.
    expectEqual(parseClaudeLog([claudeLine(id: nil, req: nil), claudeLine(id: nil, req: nil)].joined(separator: "\n")).count, 2,
                "claude log: lines with no ids are never merged")
    // Id without a request id still dedupes on the id.
    expectEqual(parseClaudeLog([claudeLine(req: nil), claudeLine(req: nil)].joined(separator: "\n")).count, 1,
                "claude log: message id alone is a key")

    // Cache writes: breakdown wins; flat-only goes to 5 minutes; an unexplained flat remainder too.
    let split = parseClaudeLine(claudeLine(flatWrite: 300, split: (100, 200)))
    expectEqual(split?.cacheWrite5mTokens, 100, "claude log: 5m write from the breakdown")
    expectEqual(split?.cacheWrite1hTokens, 200, "claude log: 1h write from the breakdown")
    let flat = parseClaudeLine(claudeLine(flatWrite: 300))
    expectEqual(flat?.cacheWrite5mTokens, 300, "claude log: flat cache write with no breakdown is priced at the 5-minute rate")
    expectEqual(flat?.cacheWrite1hTokens, 0, "claude log: flat cache write has no 1h part")
    let partial = parseClaudeLine(claudeLine(flatWrite: 350, split: (100, 200)))
    expectEqual(partial?.cacheWrite5mTokens, 150, "claude log: flat total beyond the breakdown goes to 5m")
    expectEqual(parseClaudeLine(claudeLine(input: 0, output: 0, flatWrite: 5))?.cacheWrite5mTokens, 5,
                "claude log: a cache-write-only message still counts")
}

func testClaudeCost() {
    let book = fixturePriceBook()   // claude-sonnet-x: in 3e-6, out 1.5e-5, read 3e-7, 5m 3.75e-6, 1h 6e-6, >200k tier
    let at = Date(timeIntervalSince1970: 1_790_000_000)
    func cost(_ t: ClaudeTurn) -> Double? { costOfClaudeTurn(t, priceBook: book) }
    // Cache reads are billed at the read rate, not the input rate, and 5m/1h writes at their own rates.
    let t = ClaudeTurn(timestamp: at, model: "claude-sonnet-x", inputTokens: 1000, outputTokens: 500,
                       cacheReadTokens: 2000, cacheWrite5mTokens: 100, cacheWrite1hTokens: 200)
    expect(abs((cost(t) ?? 0) - 0.012675) < 1e-9, "claude cost: input + cache read + output + 5m + 1h write, got \(cost(t) ?? -1)")
    // Input 150K alone is under the 200K tier; with 60K of cache reads the prompt is 210K and the tier applies.
    let longPrompt = ClaudeTurn(timestamp: at, model: "claude-sonnet-x", inputTokens: 150_000, outputTokens: 1000,
                                cacheReadTokens: 60_000)
    expect(abs((cost(longPrompt) ?? 0) - 0.9405) < 1e-9, "claude cost: tier threshold counts cache reads, got \(cost(longPrompt) ?? -1)")
    let shortPrompt = ClaudeTurn(timestamp: at, model: "claude-sonnet-x", inputTokens: 150_000, outputTokens: 1000)
    expect(abs((cost(shortPrompt) ?? 0) - 0.4650) < 1e-9, "claude cost: below the threshold bills the base rates, got \(cost(shortPrompt) ?? -1)")
    expect(cost(ClaudeTurn(timestamp: at, model: "claude-unknown", inputTokens: 1, outputTokens: 1)) == nil,
           "claude cost: a model with no price has no cost")
    expect(costOfClaudeTurn(t, priceBook: nil) == nil, "claude cost: no price book, no cost")
}

func testAggregateClaudeUsage() {
    let (cal, now) = codexTestCalendar()   // 2026-08-26 14:00 Denver
    func turn(_ key: String?, daysAgo: Int, hour: Int = 9, model: String = "claude-sonnet-x",
              input: Int = 1000, output: Int = 100, cacheRead: Int = 0) -> ClaudeTurn {
        let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: now))!
        return ClaudeTurn(timestamp: cal.date(byAdding: .hour, value: hour, to: day)!, model: model,
                          inputTokens: input, outputTokens: output, cacheReadTokens: cacheRead, key: key)
    }
    // $ per turn at defaults: 1000*3e-6 + 100*1.5e-5 = $0.0045
    let one = 0.0045
    let files = [
        "a.jsonl": [turn("m1", daysAgo: 0), turn("m2", daysAgo: 3), turn("m3", daysAgo: 20), turn("m4", daysAgo: 40)],
        // A resumed session replays m1 and m2 into a second file: they must not count twice.
        "b.jsonl": [turn("m1", daysAgo: 0), turn("m2", daysAgo: 3), turn("m5", daysAgo: 0, cacheRead: 10_000)],
    ]
    let s = aggregateClaudeUsage(turnsBySession: files, priceBook: fixturePriceBook(), now: now, calendar: cal)
    // m5 adds 10K cache reads at 3e-7 = $0.003 on top of $0.0045.
    expect(abs(s.todayCost - (2 * one + 0.003)) < 1e-9, "claude agg: today counts m1 and m5 once, got \(s.todayCost)")
    expectEqual(s.todayTotal, 1100 + 11_100, "claude agg: total tokens include cache reads")
    expect(abs(s.last7DaysCost - (3 * one + 0.003)) < 1e-9, "claude agg: 7 days adds m2, got \(s.last7DaysCost)")
    expect(abs(s.last30DaysCost - (4 * one + 0.003)) < 1e-9, "claude agg: 30 days adds m3, excludes m4, got \(s.last30DaysCost)")
    expect(abs(s.monthToDateCost - (4 * one + 0.003)) < 1e-9, "claude agg: month to date (Aug 6 is in August)")
    expectEqual(s.daily.count, 30, "claude agg: 30-day daily series")
    expectEqual(s.sessionsToday, 2, "claude agg: both files were active today")
    expectEqual(s.perModel.map(\.model), ["claude-sonnet-x"], "claude agg: one model over 7 days")
    expect(s.pricesAvailable && s.unpricedModelCount == 0 && !s.todayHasUnpriced, "claude agg: everything priced")

    // An unpriced model adds tokens, no cost, flags every window it is in, and is counted once.
    let mixed = aggregateClaudeUsage(turnsBySession: ["a.jsonl": [
        turn("m1", daysAgo: 0), turn("x1", daysAgo: 0, model: "claude-mystery", input: 500, output: 5),
        turn("x2", daysAgo: 20, model: "claude-mystery")]],
        priceBook: fixturePriceBook(), now: now, calendar: cal)
    expect(abs(mixed.todayCost - one) < 1e-9, "claude agg: unpriced model adds no cost")
    expectEqual(mixed.todayTotal, 1100 + 505, "claude agg: unpriced model still adds tokens")
    expect(mixed.todayHasUnpriced && mixed.last7DaysHasUnpriced && mixed.last30DaysHasUnpriced && mixed.monthToDateHasUnpriced,
           "claude agg: windows containing an unpriced model are lower bounds")
    expectEqual(mixed.unpricedModelCount, 1, "claude agg: the unpriced model is counted once")
    expectEqual(mixed.perModel.map(\.model), ["claude-sonnet-x", "claude-mystery"], "claude agg: unpriced model ranks after priced ones")

    // No price book: tokens only, nothing flagged as a lower bound.
    let bare = aggregateClaudeUsage(turnsBySession: files, now: now, calendar: cal)
    expect(!bare.pricesAvailable && bare.todayCost == 0 && !bare.todayHasUnpriced, "claude agg: no price book means no costs")

    // A turn dated in the future is ignored.
    let future = aggregateClaudeUsage(turnsBySession: ["a.jsonl": [
        ClaudeTurn(timestamp: now.addingTimeInterval(3600), model: "claude-sonnet-x", inputTokens: 5, outputTokens: 5, key: "f")]],
        priceBook: fixturePriceBook(), now: now, calendar: cal)
    expect(future.lastActivity == nil && future.todayTotal == 0, "claude agg: future-dated turns are ignored")

    // Subagent logs belong to their parent's session.
    expectEqual(claudeSessionKey(logPath: "/p/s1/subagents/agent-a.jsonl"), "/p/s1.jsonl", "claude session: subagent log")
    expectEqual(claudeSessionKey(logPath: "/p/s1.jsonl"), "/p/s1.jsonl", "claude session: main log")
    let withAgents = aggregateClaudeUsage(turnsBySession: [
        "/p/s1.jsonl": [turn("s1", daysAgo: 0)],
        "/p/s1/subagents/agent-a.jsonl": [turn("a1", daysAgo: 0)],
        "/p/s1/subagents/agent-b.jsonl": [turn("a2", daysAgo: 0)],
        "/p/s2/subagents/agent-c.jsonl": [turn("a3", daysAgo: 0)],
    ], priceBook: fixturePriceBook(), now: now, calendar: cal)
    expectEqual(withAgents.sessionsToday, 2, "claude agg: subagent logs are not extra sessions")
    expect(abs(withAgents.todayCost - 4 * one) < 1e-9, "claude agg: every grouped turn is still billed")

    // A figure that leaves an unpriced model out reads as a lower bound everywhere.
    let many = aggregateClaudeUsage(turnsBySession: ["a.jsonl": [
        turn("1", daysAgo: 0), turn("2", daysAgo: 0, model: "gpt-5.6-sol"),
        turn("3", daysAgo: 0, model: "gpt-5.6-luna"), turn("4", daysAgo: 0, model: "gpt-5.4"),
        turn("5", daysAgo: 0, model: "gpt-5.4-mini"), turn("6", daysAgo: 0, model: "claude-mystery")]],
        priceBook: fixturePriceBook(), now: now, calendar: cal)
    let manyCard = claudeUsageCard(snapshot: nil, failureReason: nil, updatedAt: now, now: now, calendar: cal,
                                   locale: Locale(identifier: "en_US"), extrasEnabled: true, summary: many)
    for block in manyCard.blocks {
        if case .breakdown(let b) = block {
            expect(b.rows.last?.value.hasPrefix("≥") == true, "claude card: partly priced Other row is a lower bound")
            expect(b.rows.first?.value.hasPrefix("≥") == false, "claude card: a priced model row is exact")
        }
        if case .dailyChart(let c) = block {
            expect(c.peakLabel?.hasPrefix("≥") == true, "claude card: chart peak is a lower bound")
            expect(c.tooltips.last?.contains("≥") == true, "claude card: chart tooltip is a lower bound")
        }
    }
    expect(manyCard.blocks.contains { if case .breakdown = $0 { return true }; return false }
           && manyCard.blocks.contains { if case .dailyChart = $0 { return true }; return false },
           "claude card: the lower-bound checks had a breakdown and a chart to look at")
}

func testClaudeUsageCardExtras() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let turns = [ClaudeTurn(timestamp: now.addingTimeInterval(-3600), model: "claude-sonnet-x", inputTokens: 1000,
                            outputTokens: 100, key: "m1")]
    let summary = aggregateClaudeUsage(turnsBySession: ["a": turns], priceBook: fixturePriceBook(), now: now, calendar: cal)
    func kinds(_ card: UsageCard) -> [String] {
        card.blocks.map {
            switch $0 {
            case .meter: return "meter"
            case .stats: return "stats"
            case .dailyChart: return "chart"
            case .breakdown: return "models"
            case .callout: return "callout"
            case .note(let n): return "note:\(n)"
            case .sectionHeader(_, _, let c): return c ? "header:collapsed" : "header:expanded"
            }
        }
    }
    let spendOnly = UsageSnapshot.parse(usageBasedFixture.data(using: .utf8)!)
    expect(spendOnly?.spendOnly != nil, "claude extras: fixture is a usage-based org")
    let card = claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                               extrasEnabled: true, summary: summary)
    expectEqual(Array(kinds(card).prefix(5)), ["meter", "header:expanded", "stats", "chart", "models"],
                "claude extras: tiles, chart and models sit beneath the spend meter")
    expect(kinds(card).contains("note:Estimated from Claude Code logs on this Mac"), "claude extras: footnote names the source")
    expect(card.blocks.contains { if case .stats(let t) = $0 { return t.map(\.label) == ["Today", "7 days", "30 days", "This month"] }; return false },
           "claude extras: the same four tiles as Codex")

    let off = claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en)
    expectEqual(kinds(off), ["meter"], "claude extras: nothing is added without a Claude projects folder")
    let waiting = claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                                  extrasEnabled: true)
    expectEqual(kinds(waiting).last, "note:Waiting for first scan…", "claude extras: waiting note before the first scan")
    let failed = claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                                 extrasEnabled: true, scanFailed: true)
    expectEqual(kinds(failed), ["meter", "callout"], "claude extras: a failed scan leaves the meter and adds a callout")
    let noPrices = claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                                   extrasEnabled: true,
                                   summary: aggregateClaudeUsage(turnsBySession: ["a": turns], now: now, calendar: cal),
                                   pricing: .unavailable)
    expect(kinds(noPrices).contains("note:Pricing unavailable") && !kinds(noPrices).contains("chart"),
           "claude extras: without prices the card says so and draws no chart")

    // Codex shows the same footnote wording.
    let codex = codexUsageCard(summary: aggregateCodexUsage(turnsBySession: [:], now: now, calendar: cal), scanFailed: false,
                               plan: nil, budget: 100, updatedAt: now, now: now, calendar: cal, locale: en)
    expect(kinds(codex).contains("note:Estimated from Codex logs on this Mac"), "codex card: footnote names the source")
}

func testPaceTooltip() {
    let head = "At an even pace you'd be at 22% by now."
    expectEqual(paceTooltip(pacePercent: 22.4, status: UsageStatusText("22% in reserve", .normal)),
                head + " You're under that, with 22% in reserve.", "pace tooltip: under")
    expectEqual(paceTooltip(pacePercent: 22, status: UsageStatusText("Runs out in 2h 10m", .warning)),
                head + " You're past that. Runs out in 2h 10m.", "pace tooltip: over with a run-out")
    expectEqual(paceTooltip(pacePercent: 22, status: UsageStatusText("11% in deficit", .warning)),
                head + " You're past that, with 11% in deficit.", "pace tooltip: over, deficit fallback")
    expectEqual(paceTooltip(pacePercent: 22, status: UsageStatusText("On pace", .normal)),
                head + " You're right on it.", "pace tooltip: on the line")
    expectEqual(paceTooltip(pacePercent: 22, status: UsageStatusText("Limit reached", .critical)),
                head + " Limit reached.", "pace tooltip: limit reached")
    expectEqual(paceTooltip(pacePercent: 22, status: nil), head, "pace tooltip: no verdict")
}

func testCollapsibleSections() {
    let (cal, now) = codexTestCalendar()
    let en = Locale(identifier: "en_US")
    let turns = [ClaudeTurn(timestamp: now.addingTimeInterval(-3600), model: "claude-sonnet-x", inputTokens: 1000,
                            outputTokens: 100, key: "m1")]
    let summary = aggregateClaudeUsage(turnsBySession: ["a": turns], priceBook: fixturePriceBook(), now: now, calendar: cal)
    let spendOnly = UsageSnapshot.parse(usageBasedFixture.data(using: .utf8)!)
    func card(_ collapsed: Set<String>, summary: ClaudeSummary? = summary) -> UsageCard {
        claudeUsageCard(snapshot: spendOnly, failureReason: nil, updatedAt: now, now: now, calendar: cal, locale: en,
                        extrasEnabled: true, summary: summary, collapsed: collapsed)
    }
    func kinds(_ c: UsageCard) -> [String] {
        c.blocks.map {
            switch $0 {
            case .meter: return "meter"
            case .stats: return "stats"
            case .dailyChart: return "chart"
            case .breakdown: return "models"
            case .callout: return "callout"
            case .note(let n): return "note:\(n)"
            case .sectionHeader(_, _, let c): return c ? "header:collapsed" : "header:expanded"
            }
        }
    }

    // Keys: one per provider, stable across releases.
    expectEqual(sectionCollapseKey(provider: .claude, section: CardSection.stats), "section_collapsed.claude.stats",
                "collapse key: provider and section")
    expect(sectionCollapseKey(provider: .claude, section: CardSection.stats) != sectionCollapseKey(provider: .codex, section: CardSection.stats),
           "collapse key: providers do not share state")

    // Nothing collapsed: one toggle row, then the usual stats.
    expect(card([]).blocks.contains(.sectionHeader(section: CardSection.stats, title: "Stats", collapsed: false)),
           "collapse: an empty set leaves the stats expanded")
    expectEqual(Array(kinds(card([])).prefix(5)), ["meter", "header:expanded", "stats", "chart", "models"], "collapse: expanded order")

    // Collapsed: the toggle row stays, the stats body and the notes hide, the meter is untouched.
    let hidden = card(Set(CardSection.all))
    expectEqual(kinds(hidden), ["meter", "header:collapsed"],
                "collapse: only the toggle row remains of the stats area, notes included")
    expect(hidden.blocks.contains(.sectionHeader(section: CardSection.stats, title: "Stats", collapsed: true)),
           "collapse: the header is titled Stats")
    expect(kinds(card([])).contains("note:Estimated from Claude Code logs on this Mac"),
           "collapse: expanded card has the footnote that collapsing hides")

    // No prices: the toggle still covers the tiles; chart and models are absent either way.
    let noPrices = aggregateClaudeUsage(turnsBySession: ["a": turns], now: now, calendar: cal)
    let bare = card([], summary: noPrices)
    expect(kinds(bare).contains("header:expanded") && !kinds(bare).contains("chart") && !kinds(bare).contains("models"),
           "collapse: without prices the toggle covers the tiles only")
    let idle = card(Set(CardSection.all), summary: aggregateClaudeUsage(turnsBySession: [:], priceBook: fixturePriceBook(),
                                                                         now: now, calendar: cal))
    expect(!kinds(idle).contains { $0.hasPrefix("header:") }, "collapse: a card with no activity has nothing to toggle")

    // The Codex card takes the same input.
    let codex = codexUsageCard(summary: aggregateCodexUsage(turnsBySession: [:], now: now, calendar: cal), scanFailed: false,
                               plan: nil, budget: 100, updatedAt: now, now: now, calendar: cal,
                               locale: en, collapsed: Set(CardSection.all))
    expect(codex.blocks.allSatisfy { if case .stats = $0 { return false }; if case .dailyChart = $0 { return false }
                                     if case .breakdown = $0 { return false }; return true },
           "collapse: codex card carries no stats body when collapsed")

    // Codex with real activity: a budget meter, then the toggle row.
    let codexTurn = CodexTurn(timestamp: now.addingTimeInterval(-3600), inputTokens: 1000, cachedInputTokens: 0,
                              outputTokens: 100, totalTokens: 1100, model: "gpt-5.6-luna")
    let active = aggregateCodexUsage(turnsBySession: ["s": [codexTurn]], priceBook: fixturePriceBook(), now: now, calendar: cal)
    func codexCard(_ collapsed: Set<String>) -> UsageCard {
        codexUsageCard(summary: active, scanFailed: false, plan: nil, budget: 100,
                       updatedAt: now, now: now, calendar: cal, locale: en, collapsed: collapsed)
    }
    expectEqual(kinds(codexCard(Set(CardSection.all))), ["meter", "header:collapsed"],
                "collapse: codex card with activity keeps the meter and the toggle row only")
    expectEqual(Array(kinds(codexCard([])).prefix(3)), ["meter", "header:expanded", "stats"],
                "collapse: codex card with activity expanded shows the header and stats")
    expect(kinds(codexCard([])).contains("note:Estimated from Codex logs on this Mac"),
           "collapse: codex expanded card has the footnote")

    // A failed usage fetch does not hide the local stats.
    let failedFetch = claudeUsageCard(snapshot: nil, failureReason: "network", updatedAt: now, now: now, calendar: cal,
                                      locale: en, extrasEnabled: true, summary: summary)
    expectEqual(Array(kinds(failedFetch).prefix(3)), ["note:Usage unavailable", "header:expanded", "stats"],
                "claude extras: a failed fetch still shows the stats")

    expectEqual(UsageCardBlock.sectionHeader(section: "stats", title: "Stats", collapsed: false).sectionID, CardSection.stats,
                "section id: the header carries it")
    expect(UsageCardBlock.note("x").sectionID == nil, "section id: notes have none")
}

print("Running ClusageTests…")
testFullLiveFixture()
testParseResetDate()
testFallbackFixture()
testBadShapeFixtures()
testPercentClamping()
testSanitizeCookie()
testOrgIdFromCookie()
testMenuBarTime()
testBand()
testMenuBarShortLabel()
testRefreshIntervalNormalize()
testParseCodexTokenCountLine()
testParseCodexModelAndLimitLines()
testAggregateCodexUsage()
testPriceBookFilter()
testPriceBookCodableAndFreshness()
testPriceBookRateRejection()
testPriceBookDateSuffixMatching()
testRequestCostPicksHighestTier()
testCodexPricing()
testBudgetBarometer()
testFormatCostAndTokens()
testCodexPlanUsageParse()
testMenuBarShortDate()
testMenuBarCountdown()
testStartOfNextMonth()
testMenuBarStyleNormalize()
testProviderVisibilityDefaults()
testProviderVisibilityToggling()
testSevenDayWindowCrossesDST()
testMonthToDateOnFirstOfMonth()
testFutureDatedTurnIsIgnored()
testLimitsOnlyLineStillReportsLimits()
testCodexPlanUsageDefensiveBranches()
testCodexPlanParseOutcome()
testCodexDailySeries()
testCodexDailySeriesAcrossDST()
testUsagePace()
testPaceStatusWording()
testDropdownTimeText()
testClaudeUsageCard()
testUsageBasedSpendParse()
testSubscriptionOrgsUnaffectedBySpend()
testBudgetMonthLabel()
testUsageBasedSpendCard()
testWorkingDays()
testWorkingDaysCards()
testCodexUsdLimit()
testCodexUsageCard()
testCodexAccountLimits()
testCodexLimitShapes()
testWeeklyOnlyParse()
testBindingWeekly()
testMenuBarWeeklyPace()
testWeeklyOnlyCard()
testIssueCenterDebounce()
testIssueCenterOrdering()
testPricingStaleness()
testIssueCenterPricing()
testPricingRetryGate()
testBudgetRemaining()
testFailureWording()
testIssuesCard()
testParseClaudeLog()
testClaudeCost()
testAggregateClaudeUsage()
testClaudeUsageCardExtras()
testCollapsibleSections()
testPaceTooltip()

// MARK: - Claude Code CLI

/// `claude -p /usage` stream-json around a `usage_report.rate_limits` value.
func cliUsageOutput(_ rateLimits: String) -> String {
    """
    {"type":"system","subtype":"init"}
    {"type":"assistant","usage_report":{"session":{},"rate_limits":\(rateLimits)}}
    {"type":"result","subtype":"success","is_error":false}
    """
}

/// Rows returned for a Max plan, 2026-12-22, with extra usage switched off.
let cliSubscriptionLimits = """
{"limits":[{"kind":"session","percent":7,"resets_at":"2026-12-22T21:20:00+00:00"},{"kind":"weekly_all","percent":4,"resets_at":"2026-12-25T14:00:00+00:00"},{"kind":"weekly_scoped","percent":0,"resets_at":"2026-12-25T14:00:00+00:00","scope":{"model":{"display_name":"Fable"}}}],"extra_usage":{"is_enabled":false,"monthly_limit":null,"used_credits":null,"utilization":null}}
"""

/// Returned for a usage-based Enterprise seat, 2026-12-22.
let cliEnterpriseLimits = """
{"limits":[],"extra_usage":{"is_enabled":true,"monthly_limit":100000,"used_credits":22675,"utilization":22.675,"currency":"USD"}}
"""

/// Signed out, `/usage` still succeeds: a session cost text and no report.
let cliSignedOutOutput = """
{"type":"system","subtype":"init"}
{"type":"assistant","message":{"content":[{"type":"text","text":"Estimated cost:        $0.0000"}]}}
{"type":"result","subtype":"success","is_error":false}
"""

func testClaudeCLIUsageOutput() {
    func parse(_ limits: String) -> ClaudeCLIUsage {
        parseClaudeUsageOutput(Data(cliUsageOutput(limits).utf8))
    }

    guard case .snapshot(let plan) = parse(cliSubscriptionLimits) else {
        expect(false, "cli parse: subscription report should parse")
        return
    }
    expectEqual(plan.session?.percent, 7, "cli parse: session")
    expectEqual(plan.weeklyAll?.percent, 4, "cli parse: weekly")
    expectEqual(plan.weeklyScoped?.label, "FABLE", "cli parse: model-scoped week")
    expectEqual(plan.session?.resetsAt, parseResetDate("2026-12-22T21:20:00+00:00"), "cli parse: session reset")
    expect(plan.spendOnly == nil, "cli parse: a plan with limits never shows a budget instead")

    guard case .snapshot(let enterprise) = parse(cliEnterpriseLimits) else {
        expect(false, "cli parse: usage-based report should parse")
        return
    }
    expectEqual(enterprise.spendOnly,
                Spend(usedMinor: 22_675, limitMinor: 100_000, currency: "USD", exponent: 2),
                "cli parse: monthly budget from extra_usage")

    let capped = cliEnterpriseLimits.replacingOccurrences(of: "\"is_enabled\":true", with: "\"is_enabled\":false")
        .replacingOccurrences(of: "22675,", with: "100000,")
    guard case .snapshot(let reached) = parse(capped) else {
        expect(false, "cli parse: a used-up budget still parses")
        return
    }
    expectEqual(reached.spendOnly?.percent, 100, "cli parse: a used-up budget shows 100%")

    let yen = #"{"limits":[],"extra_usage":{"monthly_limit":50000,"used_credits":1200,"currency":"JPY"}}"#
    guard case .snapshot(let jpy) = parse(yen) else {
        expect(false, "cli parse: non-USD budget parses")
        return
    }
    expectEqual(jpy.spendOnly?.amount(50_000), 50_000, "cli parse: yen has no minor units")

    expectEqual(parseClaudeUsageOutput(Data(cliSignedOutOutput.utf8)), .noReport, "cli parse: signed out")
    expectEqual(parseClaudeUsageOutput(Data()), .noReport, "cli parse: empty output")
    expectEqual(parse("null"), .unavailable, "cli parse: usage could not be fetched")
    expectEqual(parse(#"{"limits":null}"#), .unavailable, "cli parse: no rows to report")
    expectEqual(parse(#"{"limits":[],"extra_usage":{"is_enabled":true,"monthly_limit":null,"used_credits":10}}"#),
                .noLimits, "cli parse: no limits and no cap")
    expectEqual(parse(#"{"limits":[{"kind":"renamed","percent":3}]}"#), .badShape, "cli parse: unknown rows")
}

func testClaudeCLILocation() {
    let home = "/Users/x"
    func locate(_ executables: Set<String>, _ environment: [String: String] = [:]) -> String? {
        locateClaudeCLI(environment: environment, home: home, isExecutable: { executables.contains($0) })
    }
    expectEqual(locate(["/Users/x/.local/bin/claude", "/opt/homebrew/bin/claude"]),
                "/Users/x/.local/bin/claude", "locate: native install wins")
    expectEqual(locate(["/custom/bin/claude"], ["PATH": "/usr/bin:/custom/bin"]),
                "/custom/bin/claude", "locate: falls back to PATH")
    expect(locate([]) == nil, "locate: not installed")
    expect(locate(["/opt/homebrew/bin/claude"], ["CLUSAGE_CLAUDE_PATH": "/nowhere/claude"]) == nil,
           "locate: the override replaces the search")

    let environment = claudeCLIEnvironment(
        ["PATH": "/usr/bin", "CLAUDE_CODE_OAUTH_TOKEN": "t", "ANTHROPIC_API_KEY": "k",
         "CLAUDE_CONFIG_DIR": "/cfg", "HOME": home],
        cliPath: "/Users/x/.nvm/versions/node/v22/bin/claude")
    expect(environment["CLAUDE_CODE_OAUTH_TOKEN"] == nil, "environment: token override removed")
    expect(environment["ANTHROPIC_API_KEY"] == nil, "environment: API key removed")
    expectEqual(environment["CLAUDE_CONFIG_DIR"], "/cfg", "environment: profile kept")
    expectEqual(environment["PATH"],
                "/Users/x/.nvm/versions/node/v22/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin",
                "environment: node beside claude is found first")
}

func testClaudeCLIFailureWording() {
    expectEqual(claudeFailureText("cli_signed_out").title, "Claude Code not signed in", "wording: signed out")
    expectEqual(claudeFailureText("cli_missing").title, "Claude Code not installed", "wording: not installed")
    expectEqual(claudeFailureText("http_401").title, "Session cookie expired", "wording: expired cookie")
    expect(isTransientFailure("cli_failed") && isTransientFailure("cli_unavailable"),
           "wording: temporary CLI failures wait for a repeat")
    expect(!isTransientFailure("cli_signed_out") && !isTransientFailure("cli_missing"),
           "wording: sign-in and install problems show at once")
}

/// Runs the real fetch against a fake `claude` executable.
func testClaudeCLIFetch() async {
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent("clusage-fake-\(UUID().uuidString)")
    try! files.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: directory) }
    let claude = directory.appendingPathComponent("claude")
    // Like the real CLI with a setup-token in the environment: no plan usage.
    try! """
    #!/bin/sh
    here=$(dirname "$0")
    if [ "$1 $2" = "auth status" ]; then cat "$here/auth.json"; exit 0; fi
    if [ -n "$CLAUDE_CODE_OAUTH_TOKEN" ]; then exit 3; fi
    if [ -f "$here/hang" ]; then exec sleep 20; fi
    cat "$here/usage.jsonl"
    exit $(cat "$here/exit")
    """.write(to: claude, atomically: true, encoding: .utf8)
    try! files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)

    func fetch(usage: String, loggedIn: Bool? = true, exit: Int = 0, timeout: TimeInterval = 10) async -> FetchState {
        try! usage.write(to: directory.appendingPathComponent("usage.jsonl"), atomically: true, encoding: .utf8)
        // nil: a CLI without `auth status`, so there is nothing to read.
        let auth = loggedIn.map { "{\n  \"loggedIn\": \($0)\n}" } ?? "unknown command"
        try! auth.write(to: directory.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)
        try! "\(exit)".write(to: directory.appendingPathComponent("exit"), atomically: true, encoding: .utf8)
        return await fetchClaudeCLIUsage(
            cliPath: claude.path,
            environment: ["PATH": "/usr/bin:/bin", "CLAUDE_CODE_OAUTH_TOKEN": "setup-token"],
            home: directory.path, timeout: timeout)
    }
    func reason(_ state: FetchState) -> String? {
        if case .degraded(let reason, _) = state { return reason }
        return nil
    }
    func updatedAt(_ state: FetchState) -> Date? {
        if case .ok(_, let at) = state { return at }
        return nil
    }
    func writeCache(age: TimeInterval) {
        let milliseconds = Int((Date().timeIntervalSince1970 - age) * 1000)
        try! "{\"cachedUsageUtilization\":{\"fetchedAtMs\":\(milliseconds)}}"
            .write(to: directory.appendingPathComponent(".claude.json"), atomically: true, encoding: .utf8)
    }

    let plan = cliUsageOutput(cliSubscriptionLimits)
    let age = { (state: FetchState) -> TimeInterval in Date().timeIntervalSince(updatedAt(state) ?? .distantPast) }
    var state = await fetch(usage: plan)
    if case .ok(let snapshot, _) = state {
        expectEqual(snapshot.session?.percent, 7, "cli fetch: usage read despite a token override")
    } else {
        expect(false, "cli fetch: expected usage, got \(state)")
    }
    expect(age(state) < 30, "cli fetch: fresh without a cache file")

    writeCache(age: 1800)
    state = await fetch(usage: plan)
    expect(abs(age(state) - 1800) < 30, "cli fetch: a saved reading keeps the time it was fetched")

    writeCache(age: 7200)
    state = await fetch(usage: plan)
    expect(age(state) < 30, "cli fetch: a cache too old to be the source is ignored")

    state = await fetch(usage: cliSignedOutOutput, loggedIn: false)
    expectEqual(reason(state), "cli_signed_out", "cli fetch: signed out")
    state = await fetch(usage: cliSignedOutOutput)
    expectEqual(reason(state), "cli_no_usage", "cli fetch: signed in without plan usage")
    state = await fetch(usage: "", exit: 1)
    expectEqual(reason(state), "cli_no_usage", "cli fetch: an old CLI that exits non-zero while signed in")
    state = await fetch(usage: "", loggedIn: false, exit: 1)
    expectEqual(reason(state), "cli_signed_out", "cli fetch: a failed run while signed out")
    state = await fetch(usage: "", loggedIn: nil, exit: 1)
    expectEqual(reason(state), "cli_failed", "cli fetch: the command failed and auth status says nothing")

    try! Data().write(to: directory.appendingPathComponent("hang"))
    let started = Date()
    state = await fetch(usage: plan, timeout: 0.5)
    expectEqual(reason(state), "cli_failed", "cli fetch: a hung command times out")
    expect(Date().timeIntervalSince(started) < 10, "cli fetch: the timeout ends the wait")
}

func testClaudeUsageSource() async {
    let snapshot = UsageSnapshot(session: Bucket(percent: 1, resetsAt: nil, label: "5H"),
                                 weeklyScoped: nil, weeklyAll: nil)
    let viaCLI = FetchState.ok(snapshot, updatedAt: Date(timeIntervalSince1970: 1))
    let viaCookie = FetchState.ok(snapshot, updatedAt: Date(timeIntervalSince1970: 2))
    func failed(_ reason: String) -> FetchState {
        .degraded(reason: reason, updatedAt: Date(timeIntervalSince1970: 3))
    }
    func resolve(installed: Bool = true, hasCookie: Bool = true,
                 cli: FetchState, cookie: FetchState) async -> FetchState {
        await resolveClaudeUsage(cliPath: installed ? "/bin/claude" : nil, cookie: hasCookie ? "c" : nil,
                                 viaCLI: { _ in cli }, viaCookie: { _ in cookie })
    }
    func reason(_ state: FetchState) -> String? {
        if case .degraded(let reason, _) = state { return reason }
        return nil
    }

    var state = await resolve(cli: viaCLI, cookie: viaCookie)
    expectEqual(state, viaCLI, "source: Claude Code is the default when installed")
    state = await resolve(installed: false, cli: viaCLI, cookie: viaCookie)
    expectEqual(state, viaCookie, "source: the cookie without Claude Code")
    state = await resolve(installed: false, cli: viaCLI, cookie: failed("http_401"))
    expectEqual(state, failed("http_401"), "source: an expired cookie without Claude Code")
    for failure in ["cli_signed_out", "cli_no_usage", "cli_unavailable", "cli_failed", "bad_shape"] {
        state = await resolve(cli: failed(failure), cookie: viaCookie)
        expectEqual(state, viaCookie, "source: falls back to the cookie on \(failure)")
        state = await resolve(cli: failed(failure), cookie: failed("http_401"))
        expectEqual(state, failed(failure), "source: \(failure) is reported over an expired cookie")
    }
    state = await resolve(hasCookie: false, cli: failed("cli_signed_out"), cookie: viaCookie)
    expectEqual(state, failed("cli_signed_out"), "source: no cookie to fall back to")
    state = await resolve(installed: false, hasCookie: false, cli: viaCLI, cookie: viaCookie)
    expectEqual(reason(state), "cli_missing", "source: nothing to read from")
}

// Called here, not with the calls above: main.swift initializes the CLI fixtures in order.
testClaudeCLIUsageOutput()
testClaudeCLILocation()
testClaudeCLIFailureWording()
await testClaudeCLIFetch()
await testClaudeUsageSource()

if failures == 0 {
    print("OK — all tests passed")
    exit(0)
} else {
    print("\(failures) failure(s)")
    exit(1)
}
