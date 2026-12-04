/// PricingStore.swift — fetches LiteLLM's price file and keeps the filtered copy on disk.
///
/// The only network request the app makes besides claude.ai and chatgpt.com. It
/// sends no user data (a plain GET with `If-None-Match`), is skipped while the
/// cache is under 24 hours old, and runs off the main thread: the file is 5 MB
/// of JSON that is filtered to ~100 KB before it is stored.
///
/// A failed or unparseable response never replaces a good cache, and a cache
/// that cannot be decoded (corrupt, or written by an older schema) is treated as
/// absent so the next refresh rebuilds it.

import ClusageCore
import Foundation

final class PricingStore: Sendable {

    static let sourceURL = URL(string:
        "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json")!

    private let cacheURL: URL?

    /// `cacheURL` is injectable so a test or tool can point at a scratch file.
    init(cacheURL: URL? = PricingStore.defaultCacheURL()) {
        self.cacheURL = cacheURL
    }

    /// The `-v1` suffix is the schema version: a future shape change gets a new
    /// file name and the old one is simply never read.
    static func defaultCacheURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Clusage", isDirectory: true)
            .appendingPathComponent("litellm-prices-v1.json")
    }

    /// The cached book regardless of age, or nil when there is none or it does
    /// not decode. Blocking file read of ~100 KB; call off the main thread.
    func load() -> PriceBook? {
        guard let cacheURL, let data = try? Data(contentsOf: cacheURL),
              let book = try? JSONDecoder().decode(PriceBook.self, from: data),
              !book.models.isEmpty
        else { return nil }
        return book
    }

    /// Download new prices unless the cache is under 24 hours old.
    /// `.notModified` covers both "cache still current" and a 304 from the server.
    func refreshIfNeeded(now: Date = Date()) async -> PricingOutcome {
        let cached = load()
        if let cached, cached.isFresh(now: now) { return .notModified }

        var request = URLRequest(url: Self.sourceURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("gzip", forHTTPHeaderField: "Accept-Encoding")
        // Only send the validator when we actually hold the matching cache, so a
        // 304 always has something to refresh.
        if let etag = cached?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 120
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let http: HTTPURLResponse
        do {
            let (body, response) = try await session.data(for: request)
            guard let h = response as? HTTPURLResponse else { return .failed("not an HTTP response") }
            data = body
            http = h
        } catch {
            return .failed("network error: \(error.localizedDescription)")
        }

        switch http.statusCode {
        case 304:
            guard let cached else { return .failed("304 without a cached price book") }
            return store(cached.touched(at: now)) ? .notModified : .failed("could not write the price cache")
        case 200:
            // Fail closed: an empty or reshaped file keeps the existing cache.
            guard let book = PriceBook.filter(litellmJSON: data, fetchedAt: now,
                                              etag: http.value(forHTTPHeaderField: "ETag"))
            else { return .failed("price file had no usable models") }
            return store(book) ? .fresh : .failed("could not write the price cache")
        default:
            return .failed("HTTP \(http.statusCode)")
        }
    }

    private func store(_ book: PriceBook) -> Bool {
        guard let cacheURL, let data = try? JSONEncoder().encode(book) else { return false }
        do {
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
