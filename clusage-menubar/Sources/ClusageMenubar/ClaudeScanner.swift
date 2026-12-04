/// ClaudeScanner.swift — filesystem scan of Claude Code session logs.
///
/// Reads <claude home>/projects/**/*.jsonl, where <claude home> is
/// $CLUSAGE_CLAUDE_HOME (tests), else $CLAUDE_CONFIG_DIR (Claude Code's own
/// override), else ~/.claude. Subagent logs live in the same tree and are billed,
/// so every .jsonl is read. The pure parsing and aggregation are in
/// ClusageCore/ClaudeUsage.swift.
///
/// WHY the per-file cache: a heavy user has hundreds of MB of logs. Session files
/// only grow, so (size, mtime) is a reliable change signal: after the first scan a
/// refresh re-reads only the few files still being written. The cache holds tokens
/// (never dollars) so a new price book re-prices history without re-parsing, and it
/// is persisted so a relaunch does not re-parse either.
///
/// WHY mtime pre-filter: only files touched in the last 32 days can contribute to
/// the 30-day and month windows (the margin absorbs timezone and rollover edges).

import ClusageCore
import Foundation

enum ClaudeScanState {
    case ok(ClaudeSummary, updatedAt: Date)
    /// reasons: "no_projects_dir" / "scan_failed" / "partial_read". `summary` is
    /// set only for "partial_read": the totals from the files that could be read,
    /// so the card keeps showing data (possibly low) next to the warning.
    case degraded(reason: String, updatedAt: Date, summary: ClaudeSummary? = nil)
}

final class ClaudeScanner: @unchecked Sendable {

    static let shared = ClaudeScanner()

    /// Days of history the scan covers (30-day window + rollover margin).
    private static let windowDays: Double = 32

    private struct CacheEntry: Codable {
        let mtime: Date
        let size: Int
        let turns: [ClaudeTurn]
    }

    /// Guards `cache`; overlapping manual refreshes must not corrupt it.
    private let lock = NSLock()
    private var cache: [String: CacheEntry] = [:]
    private var cacheLoaded = false
    /// Rewriting megabytes of JSON on every refresh would be wasted work while every
    /// file is a cache hit, so the file is written only after the cache changed.
    private var cacheDirty = false

    // MARK: - Roots

    /// The Claude home directory.
    static func claudeHome() -> URL {
        let env = ProcessInfo.processInfo.environment
        for key in ["CLUSAGE_CLAUDE_HOME", "CLAUDE_CONFIG_DIR"] {
            if let value = env[key], !value.isEmpty { return URL(fileURLWithPath: value) }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    static func projectsRoot() -> URL {
        claudeHome().appendingPathComponent("projects", isDirectory: true)
    }

    /// True when Claude Code has a projects folder here: the signal that decides
    /// whether the Claude card gets cost extras at all.
    static func hasLogs() -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: projectsRoot().path, isDirectory: &isDir) && isDir.boolValue
    }

    // MARK: - Disk persistence

    /// `creatingDirectory` is opt-in so reads never create the folder.
    private static func cacheFileURL(creatingDirectory: Bool = false) -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let dir = base.appendingPathComponent("Clusage", isDirectory: true)
        if creatingDirectory {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("claude-scan-cache-v1.json")
    }

    private func loadCacheIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let url = Self.cacheFileURL(),
              let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: CacheEntry].self, from: data)
        else { return }
        cache = stored
    }

    private func persistCache() {
        lock.lock()
        let dirty = cacheDirty
        let snapshot = cache
        if dirty { cacheDirty = false }
        lock.unlock()
        guard dirty else { return }
        guard let url = Self.cacheFileURL(creatingDirectory: true),
              let data = try? JSONEncoder().encode(snapshot)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Scan

    /// Blocking scan; call off the main thread. `priceBook` is applied at
    /// aggregation time only.
    func scan(priceBook: PriceBook?, now: Date = Date()) -> ClaudeScanState {
        loadCacheIfNeeded()
        let root = Self.projectsRoot()
        guard Self.hasLogs() else { return .degraded(reason: "no_projects_dir", updatedAt: now) }

        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        // A folder that cannot be listed (permissions) must not read as "no usage":
        // enumerator reports unreadable directories through this handler.
        nonisolated(unsafe) var failedToRead = false
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
            errorHandler: { _, _ in failedToRead = true; return true })
        else { return .degraded(reason: "scan_failed", updatedAt: now) }

        let cutoff = now.addingTimeInterval(-Self.windowDays * 24 * 3600)
        var turnsByFile: [String: [ClaudeTurn]] = [:]
        var seenPaths = Set<String>()
        // Files (or folders) that could not be read. Totals from the rest are
        // still shown, but the result is flagged because they may be low.
        var unreadable = 0

        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                // Cannot tell whether it is in the window: keep its cache entry
                // and last-good turns, and report it.
                unreadable += 1
                seenPaths.insert(url.path)
                if let kept = cachedEntry(for: url), !kept.turns.isEmpty { turnsByFile[url.path] = kept.turns }
                continue
            }
            guard values.isRegularFile == true,
                  let mtime = values.contentModificationDate,
                  mtime >= cutoff
            else { continue }
            seenPaths.insert(url.path)
            let turns: [ClaudeTurn]
            if let t = cachedTurns(for: url, mtime: mtime, size: values.fileSize ?? 0, cutoff: cutoff) {
                turns = t
            } else {
                unreadable += 1
                turns = cachedEntry(for: url)?.turns ?? []
            }
            if !turns.isEmpty { turnsByFile[url.path] = turns }
        }
        if failedToRead && seenPaths.isEmpty { return .degraded(reason: "scan_failed", updatedAt: now) }
        if failedToRead { unreadable += 1 }

        // Drop entries for files that aged out or were deleted.
        lock.lock()
        let before = cache.count
        cache = cache.filter { seenPaths.contains($0.key) }
        if cache.count != before { cacheDirty = true }
        lock.unlock()
        persistCache()

        let summary = aggregateClaudeUsage(turnsBySession: turnsByFile, priceBook: priceBook, now: now)
        if unreadable > 0 { return .degraded(reason: "partial_read", updatedAt: now, summary: summary) }
        return .ok(summary, updatedAt: now)
    }

    private func cachedEntry(for url: URL) -> CacheEntry? {
        lock.lock()
        defer { lock.unlock() }
        return cache[url.path]
    }

    /// nil when the file could not be read. A failed read is never cached: it
    /// would otherwise stand in for "no usage" until the file changes, and would
    /// replace the last good entry for the path.
    private func cachedTurns(for url: URL, mtime: Date, size: Int, cutoff: Date) -> [ClaudeTurn]? {
        if let hit = cachedEntry(for: url), hit.mtime == mtime, hit.size == size { return hit.turns }

        guard let turns = Self.parseFile(at: url, cutoff: cutoff) else { return nil }
        lock.lock()
        cache[url.path] = CacheEntry(mtime: mtime, size: size, turns: turns)
        cacheDirty = true
        lock.unlock()
        return turns
    }

    /// `"input_tokens"` appears in every usage block and in few other lines, so it
    /// is a cheap pre-filter run on raw bytes (String.contains is grapheme-aware and
    /// roughly 10x slower over hundreds of thousands of lines; see CodexScanner).
    private static let usageMarker = Array(#""input_tokens""#.utf8)

    /// nil when the file cannot be read. Turns from one file, deduplicated within the file and trimmed to the scan
    /// window. Decoding per line contains damage: a half-written multi-byte
    /// character at the tail of a file Claude Code is appending to skips only that
    /// line instead of discarding the file (and caching the empty result).
    private static func parseFile(at url: URL, cutoff: Date) -> [ClaudeTurn]? {
        // .mappedIfSafe avoids copying hundreds of MB; logs only grow.
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var turns: [ClaudeTurn] = []
        for lineBytes in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            guard CodexScanner.byteSearch(lineBytes, usageMarker),
                  let line = String(data: Data(lineBytes), encoding: .utf8),
                  let turn = parseClaudeLine(line),
                  turn.timestamp >= cutoff
            else { continue }
            turns.append(turn)
        }
        return dedupeClaudeTurns(turns)
    }
}
