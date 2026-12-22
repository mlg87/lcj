/// UsageFetcher.swift — Claude plan usage, from the Claude Code CLI or claude.ai.
///
/// Source selection and the CLI path live in ClusageCore/ClaudeCLI.swift. This file
/// holds the cookie fetch: the pasted session cookie stored via CookieStore
/// (UserDefaults), ported from Artzainnn/ClaudeUsageBar (249★, shipping). Headers
/// copied verbatim — claude.ai fronts with bot protection; a browser UA +
/// Origin/Referer passes it.
///
/// Cookie failure vocabulary: no_org_id / network / http_401 / http_5xx / bad_shape

import ClusageCore
import Foundation

// MARK: - Fetcher

private let browserUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

final class UsageFetcher: @unchecked Sendable {
    private let session: URLSession
    /// Called on the main thread with each new FetchState.
    var onUpdate: ((FetchState) -> Void)?
    /// A CLI check can take seconds while the timer, wake and ⌘R all ask for one.
    @MainActor private var inFlight = false
    /// Set when the cookie changes during a fetch, which may still be using the old one.
    @MainActor private var fetchAgain = false

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 15
        // WHY disable cookie storage: we send the pasted Cookie header verbatim.
        // Default URLSession cookie storage would capture Set-Cookie responses and
        // merge/override our header on later requests, making behavior drift from
        // the pasted value. Disable both directions.
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        session = URLSession(configuration: config)
    }

    /// Fire-and-forget fetch; calls onUpdate on the main actor when done.
    ///
    /// WHY @MainActor + plain Task (not Task.detached): Swift 6 strict concurrency forbids
    /// sending a non-Sendable closure (onUpdate) across task boundaries. A Task created from
    /// a @MainActor context inherits that context; after the awaited nonisolated fetch returns,
    /// control resumes on the main actor so onUpdate is safe to invoke directly.
    @MainActor
    func fetchNow(cookieChanged: Bool = false) {
        // Any other request is answered by the fetch already running.
        guard !inFlight else {
            if cookieChanged { fetchAgain = true }
            return
        }
        inFlight = true
        let s = session
        Task {
            repeat {
                fetchAgain = false
                let state = await Self.fetch(session: s)
                // Back on the main actor after await — onUpdate access is safe.
                self.onUpdate?(state)
            } while fetchAgain
            inFlight = false
        }
    }

    /// Build a request with the browser headers claude.ai requires.
    ///
    /// WHY these headers: claude.ai uses bot protection; a Chrome browser UA plus
    /// Origin/Referer/authority are required to get a 200 (verified by ClaudeUsageBar).
    /// Copied verbatim from the reference implementation.
    private static func claudeRequest(url: URL, cookie: String) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue(cookie, forHTTPHeaderField: "Cookie")
        r.setValue("*/*", forHTTPHeaderField: "Accept")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("https://claude.ai", forHTTPHeaderField: "Origin")
        r.setValue("https://claude.ai", forHTTPHeaderField: "Referer")
        r.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        r.setValue("claude.ai", forHTTPHeaderField: "authority")
        return r
    }

    private static func fetch(session: URLSession) async -> FetchState {
        let now = Date()

        // CLUSAGE_USAGE_FIXTURE: path to a usage response body parsed instead of fetching,
        // so a plan shape this account does not have can be drawn in the real menu bar.
        let environment = ProcessInfo.processInfo.environment
        if let path = environment["CLUSAGE_USAGE_FIXTURE"], !path.isEmpty {
            guard let data = FileManager.default.contents(atPath: path),
                  let snapshot = UsageSnapshot.parse(data) else {
                return .degraded(reason: "bad_shape", updatedAt: now)
            }
            return .ok(snapshot, updatedAt: now)
        }

        let home = NSHomeDirectory()
        return await resolveClaudeUsage(
            cliPath: locateClaudeCLI(environment: environment, home: home),
            cookie: CookieStore.load(),
            viaCLI: { await fetchClaudeCLIUsage(cliPath: $0, environment: environment, home: home) },
            viaCookie: { await fetchWithCookie($0, session: session) })
    }

    private static func fetchWithCookie(_ cookie: String, session: URLSession) async -> FetchState {
        let now = Date()

        // Try to extract orgId from the cookie (free operation for devtools copies that
        // include lastActiveOrg=). Fall back to /api/bootstrap for cookies that omit it:
        // some partial pastes don't carry the org UUID. ClaudeUsageBar does the same.
        var org = orgId(fromCookie: cookie)
        if org == nil {
            let url = URL(string: "https://claude.ai/api/bootstrap")!
            switch await get(url, cookie: cookie, session: session) {
            case .failure(let failure):
                return .degraded(reason: failure.reason, updatedAt: now)
            case .success(let data):
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return .degraded(reason: "bad_shape", updatedAt: now)
                }
                org = (json["account"] as? [String: Any])?["lastActiveOrgId"] as? String
            }
        }
        guard let orgId = org, !orgId.isEmpty else {
            return .degraded(reason: "no_org_id", updatedAt: now)
        }

        let usageURL = URL(string: "https://claude.ai/api/organizations/\(orgId)/usage")!
        switch await get(usageURL, cookie: cookie, session: session) {
        case .failure(let failure):
            return .degraded(reason: failure.reason, updatedAt: now)
        case .success(let data):
            guard let snapshot = UsageSnapshot.parse(data) else {
                return .degraded(reason: "bad_shape", updatedAt: now)
            }
            return .ok(snapshot, updatedAt: now)
        }
    }

    private struct RequestFailure: Error { let reason: String }

    /// The body of a 200 response, else the failure reason.
    private static func get(_ url: URL, cookie: String, session: URLSession) async -> Result<Data, RequestFailure> {
        guard let (data, response) = try? await session.data(for: claudeRequest(url: url, cookie: cookie)),
              let http = response as? HTTPURLResponse
        else { return .failure(RequestFailure(reason: "network")) }
        switch http.statusCode {
        case 200:      return .success(data)
        case 401, 403: return .failure(RequestFailure(reason: "http_401"))
        default:       return .failure(RequestFailure(reason: "http_5xx"))
        }
    }
}
