/// ClaudeCLI.swift — plan usage read from the installed Claude Code CLI, with the
/// pasted session cookie as the fallback.
///
/// `claude -p /usage` is answered by Claude Code itself (no model request) using its
/// own saved login, so Clusage never reads or stores those credentials.
///
/// Failure vocabulary added here: cli_missing / cli_signed_out / cli_no_usage /
/// cli_unavailable / cli_failed (plus bad_shape, shared with the cookie fetch).

import Foundation

/// The outcome of a Claude usage fetch.
public enum FetchState: Equatable, Sendable {
    case ok(UsageSnapshot, updatedAt: Date)
    case degraded(reason: String, updatedAt: Date)
}

// MARK: - Source selection

/// Claude Code when it is installed, else the session cookie. A saved cookie also
/// covers any Claude Code failure; if both fail, the Claude Code failure is the one
/// returned, because fixing that ends the need for a cookie.
public func resolveClaudeUsage(cliPath: String?, cookie: String?,
                               viaCLI: @Sendable (String) async -> FetchState,
                               viaCookie: @Sendable (String) async -> FetchState) async -> FetchState {
    guard let cliPath else {
        guard let cookie else { return .degraded(reason: "cli_missing", updatedAt: Date()) }
        return await viaCookie(cookie)
    }
    let usage = await viaCLI(cliPath)
    guard case .degraded = usage, let cookie else { return usage }
    let fallback = await viaCookie(cookie)
    if case .ok = fallback { return fallback }
    return usage
}

// MARK: - Locating the CLI

/// The `claude` executable, or nil when Claude Code is not installed.
///
/// WHY a list of install locations and no shell: an app started from Finder gets
/// `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, and asking a login shell runs the user's
/// startup files on every refresh. `CLUSAGE_CLAUDE_PATH` replaces the search.
public func locateClaudeCLI(environment: [String: String], home: String,
                            isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
    if let override = environment["CLUSAGE_CLAUDE_PATH"], !override.isEmpty {
        return isExecutable(override) ? override : nil
    }
    var directories = [
        "\(home)/.local/bin",           // native installer
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "\(home)/.claude/local",        // older local install
        "\(home)/.npm-global/bin",
        "\(home)/.volta/bin",
        "\(home)/.bun/bin",
        "\(home)/.local/share/mise/shims",
        "\(home)/.asdf/shims",
    ]
    let nvm = "\(home)/.nvm/versions/node"
    let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []
    directories += versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        .map { "\(nvm)/\($0)/bin" }
    directories += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    return directories.lazy.map { "\($0)/claude" }.first(where: isExecutable)
}

/// Variables that send Claude Code to a credential or provider other than its saved
/// claude.ai login, or stop it from asking for usage.
private let claudeOverrideVariables = [
    // A `claude setup-token` token cannot read plan usage, and it hides the saved login.
    "CLAUDE_CODE_OAUTH_TOKEN",
    "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL",
    "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
    "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
]

/// The environment the CLI runs in. npm installs are `#!/usr/bin/env node` scripts,
/// so the directory holding `claude` (where `node` sits too) goes first on PATH.
public func claudeCLIEnvironment(_ base: [String: String], cliPath: String) -> [String: String] {
    var environment = base
    for name in claudeOverrideVariables { environment[name] = nil }
    // A background usage check must not update the user's CLI.
    environment["DISABLE_AUTOUPDATER"] = "1"
    let inherited = base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    let directory = (cliPath as NSString).deletingLastPathComponent
    environment["PATH"] = "\(directory):/opt/homebrew/bin:/usr/local/bin:\(inherited)"
    return environment
}

// MARK: - Output parsing

/// What a `claude -p /usage --output-format stream-json` run reported.
public enum ClaudeCLIUsage: Equatable, Sendable {
    case snapshot(UsageSnapshot)
    /// No `usage_report`: signed out, not a claude.ai login, or an old CLI.
    case noReport
    /// A report without plan usage: Claude Code could not fetch it.
    case unavailable
    /// A report with no limit and no monthly cap.
    case noLimits
    case badShape
}

public func parseClaudeUsageOutput(_ output: Data) -> ClaudeCLIUsage {
    for line in output.split(separator: UInt8(ascii: "\n")) {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let report = event["usage_report"] as? [String: Any] else { continue }
        guard let rateLimits = report["rate_limits"] as? [String: Any],
              let limits = rateLimits["limits"] as? [[String: Any]] else { return .unavailable }
        if let snapshot = UsageSnapshot.parse(usageReportRateLimits: rateLimits) { return .snapshot(snapshot) }
        return limits.isEmpty ? .noLimits : .badShape
    }
    return .noReport
}

/// When Claude Code last received usage from Anthropic, from the cache it keeps in
/// `.claude.json`. nil when unreadable or too old to be what was just reported.
///
/// WHY: when the usage endpoint rate-limits it, Claude Code answers from a saved
/// reading up to 60 minutes old and still reports success.
func claudeUsageFetchTime(configFile: URL, now: Date) -> Date? {
    guard let data = try? Data(contentsOf: configFile),
          let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let cache = config["cachedUsageUtilization"] as? [String: Any],
          let milliseconds = cache["fetchedAtMs"] as? NSNumber
    else { return nil }
    let fetched = Date(timeIntervalSince1970: milliseconds.doubleValue / 1000)
    return (0...3600).contains(now.timeIntervalSince(fetched)) ? fetched : nil
}

// MARK: - Running the CLI

/// Runs Claude Code and returns the usage it reports, or why it reported none.
public func fetchClaudeCLIUsage(cliPath: String, environment: [String: String], home: String,
                                timeout: TimeInterval = 30) async -> FetchState {
    let childEnvironment = claudeCLIEnvironment(environment, cliPath: cliPath)
    // --safe-mode keeps the user's hooks, plugins and MCP servers from starting on every refresh.
    let run = await runCommand(cliPath, ["--safe-mode", "-p", "/usage", "--output-format", "stream-json",
                                         "--verbose", "--no-session-persistence"],
                               environment: childEnvironment, timeout: timeout)
    let now = Date()
    switch parseClaudeUsageOutput(run?.stdout ?? Data()) {
    case .snapshot(let snapshot):
        let configDirectory = environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? home
        let configFile = URL(fileURLWithPath: configDirectory).appendingPathComponent(".claude.json")
        return .ok(snapshot, updatedAt: claudeUsageFetchTime(configFile: configFile, now: now) ?? now)
    case .unavailable: return .degraded(reason: "cli_unavailable", updatedAt: now)
    case .noLimits:    return .degraded(reason: "cli_no_usage", updatedAt: now)
    case .badShape:    return .degraded(reason: "bad_shape", updatedAt: now)
    case .noReport:    break
    }
    // Signed out, `/usage` still exits 0, so only `auth status` tells why nothing came back.
    let status = await runCommand(cliPath, ["auth", "status"], environment: childEnvironment, timeout: timeout)
    let auth = status.flatMap { try? JSONSerialization.jsonObject(with: $0.stdout) as? [String: Any] }
    let loggedIn = auth?["loggedIn"] as? Bool
    if loggedIn == false { return .degraded(reason: "cli_signed_out", updatedAt: now) }
    // An old CLI rejects the newer flags and exits non-zero; signed in, updating it is the fix.
    // A run that never finished says nothing about the version.
    let noUsage = run.map { $0.status == 0 || loggedIn == true } ?? false
    return .degraded(reason: noUsage ? "cli_no_usage" : "cli_failed", updatedAt: now)
}

/// A finished command; nil when it could not start or ran past `timeout`.
private func runCommand(_ path: String, _ arguments: [String], environment: [String: String],
                        timeout: TimeInterval) async -> (status: Int32, stdout: Data)? {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            continuation.resume(returning: runBlocking(path, arguments, environment: environment, timeout: timeout))
        }
    }
}

/// WHY stdout goes to a file, not a pipe: a pipe needs draining while the process runs,
/// and reading it to the end hangs if a child of `claude` outlives it.
private func runBlocking(_ path: String, _ arguments: [String], environment: [String: String],
                         timeout: TimeInterval) -> (status: Int32, stdout: Data)? {
    let files = FileManager.default
    let output = files.temporaryDirectory.appendingPathComponent("clusage-claude-\(UUID().uuidString).jsonl")
    guard files.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]),
          let handle = try? FileHandle(forWritingTo: output) else { return nil }
    defer {
        try? handle.close()
        try? files.removeItem(at: output)
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = files.temporaryDirectory
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = handle
    process.standardError = FileHandle.nullDevice
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    do { try process.run() } catch { return nil }

    if exited.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        if exited.wait(timeout: .now() + 2) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            exited.wait()
        }
        return nil
    }
    return (process.terminationStatus, (try? Data(contentsOf: output)) ?? Data())
}
