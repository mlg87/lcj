/// PriceBook.swift — model prices from LiteLLM, filtered to what the app uses.
///
/// WHY LiteLLM and not a table in the app: a hard-coded table went stale
/// silently (a promotional rate expired and nobody noticed) and mis-priced any
/// model it did not list. The app now downloads
/// model_prices_and_context_window.json (5 MB raw, ~280 KB gzipped), keeps only
/// the standard-tier OpenAI/Anthropic chat models, and caches that. There is
/// deliberately no bundled copy, no built-in table and no default rate: a model
/// is matched by exact name or exact name plus a date suffix, otherwise it has
/// no price, no cost, and the UI says so.
///
/// This file is pure Foundation (no I/O) so ClusageTests can exercise the
/// filter and the cost math; the fetch and the cache file live in
/// ClusageMenubar/PricingStore.swift.

import Foundation

// MARK: - Model

/// The rates that apply to a request whose input exceeds `aboveTokens`
/// (LiteLLM's `*_above_<N>k_tokens` fields). The whole request is repriced.
/// A nil rate means the file did not give one for this tier; `requestCost`
/// then uses the base rate for it.
public struct PriceTier: Codable, Equatable, Sendable {
    public let aboveTokens: Int
    public let input: Double?
    public let output: Double?
    public let cacheRead: Double?
    public let cacheWrite5m: Double?
    public let cacheWrite1h: Double?

    public init(aboveTokens: Int, input: Double? = nil, output: Double? = nil,
                cacheRead: Double? = nil, cacheWrite5m: Double? = nil, cacheWrite1h: Double? = nil) {
        self.aboveTokens = aboveTokens
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
    }
}

/// USD per token (not per million: LiteLLM's unit, so no conversion can drift).
public struct ModelPrice: Codable, Equatable, Sendable {
    public let input: Double
    public let output: Double
    /// nil when the file has no cache-read rate; `requestCost` bills cached
    /// tokens at the input rate then.
    public let cacheRead: Double?
    /// 5-minute cache write (`cache_creation_input_token_cost`).
    public let cacheWrite5m: Double?
    /// 1-hour cache write (`cache_creation_input_token_cost_above_1hr`).
    public let cacheWrite1h: Double?
    public let tiers: [PriceTier]

    public init(input: Double, output: Double, cacheRead: Double? = nil,
                cacheWrite5m: Double? = nil, cacheWrite1h: Double? = nil,
                tiers: [PriceTier] = []) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
        self.tiers = tiers
    }
}

/// Why costs can be absent from a card (a card with prices needs no status).
public enum PricingStatus: Equatable, Sendable {
    case ready
    /// No price book yet and a fetch is expected to deliver one.
    case loading
    /// No price book and the fetch failed.
    case unavailable
}

/// Why a price download failed. The kind decides whether a repeat is worth
/// waiting for (`isTransient`) and which advice applies.
public struct PricingFailure: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case network
        case http(Int)
        /// The response was not usable: not HTTP, not a price file, no models.
        case badData
    }

    public let kind: Kind
    /// Short text for the issue detail, e.g. "HTTP 404" or the system's network error.
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// Network errors and 5xx clear up by themselves; a 4xx or a changed file
    /// shape will not, so those raise an issue at once.
    public var isTransient: Bool {
        switch kind {
        case .network: return true
        case .http(let code): return code >= 500
        case .badData: return false
        }
    }

    /// Only a network error is fixed by checking the connection.
    public var suggestsNetworkCheck: Bool { kind == .network }
}

/// Result of one `PricingStore.refreshIfNeeded` call; the issues framework
/// reports from it.
public enum PricingOutcome: Equatable, Sendable {
    /// New prices downloaded and cached.
    case fresh
    /// The cache is current: either a 304 or still inside the 24-hour window.
    case notModified
    /// Prices were downloaded (or revalidated) and are in use, but the cache
    /// file could not be written; the associated text is the underlying error.
    case cacheWriteFailed(String)
    case failed(PricingFailure)
}

/// Minimum gap between download attempts after a failure, so a persistent
/// failure does not re-download ~5 MB on every refresh tick.
public let pricingRetryInterval: TimeInterval = 3600

/// Whether a refresh tick may start a download: the book is missing or older
/// than 24 hours, and the last failed attempt is at least an hour old.
public func shouldAttemptPricingRefresh(book: PriceBook?, lastFailureAt: Date?, now: Date) -> Bool {
    if let book, book.isFresh(now: now) { return false }
    if let lastFailureAt, now.timeIntervalSince(lastFailureAt) < pricingRetryInterval { return false }
    return true
}

public struct PriceBook: Codable, Equatable, Sendable {
    public let fetchedAt: Date
    public let etag: String?
    public let models: [String: ModelPrice]

    public init(fetchedAt: Date, etag: String?, models: [String: ModelPrice]) {
        self.fetchedAt = fetchedAt
        self.etag = etag
        self.models = models
    }

    /// How long a cached book is used without asking the server again.
    public static let maxAge: TimeInterval = 24 * 3600

    /// A `fetchedAt` in the future (clock change) counts as fresh: refetching on
    /// every launch until the clock catches up would not help anyone.
    public func isFresh(now: Date) -> Bool {
        now.timeIntervalSince(fetchedAt) < Self.maxAge
    }

    /// The same prices, stamped as checked `now` (a 304 response).
    public func touched(at now: Date) -> PriceBook {
        PriceBook(fetchedAt: now, etag: etag, models: models)
    }

    /// Exact key, then `model` without its date suffix (`-YYYY-MM-DD` or
    /// `-YYYYMMDD`, e.g. "gpt-5.6-luna-2026-08-01"). WHY only a date suffix: a bare
    /// prefix priced an unlisted "gpt-5.9-foo" or "claude-opus-4-5" at the rate of
    /// "gpt-5" or "claude-opus-4", a different model. nil when nothing matches: the
    /// caller shows no cost rather than a wrong one.
    public func price(forModel model: String?) -> ModelPrice? {
        guard let model, !model.isEmpty else { return nil }
        if let exact = models[model] { return exact }
        for length in [9, 11] where Self.isDateSuffix(model.suffix(length)) {
            return models[String(model.dropLast(length))]
        }
        return nil
    }

    /// "-YYYY-MM-DD" or "-YYYYMMDD" (ASCII digits only).
    private static func isDateSuffix(_ rest: Substring) -> Bool {
        let shape = String(rest.map { $0.isASCII && $0.isNumber ? "d" : $0 })
        return shape == "-dddd-dd-dd" || shape == "-dddddddd"
    }
}

// MARK: - Filtering LiteLLM's file

extension PriceBook {
    private static let providers: Set<String> = ["openai", "anthropic"]
    private static let modes: Set<String> = ["chat", "responses"]

    /// LiteLLM fields that can carry an `_above_<N>k_tokens` tier.
    private static let tierBases: Set<String> = [
        "input_cost_per_token", "output_cost_per_token",
        "cache_read_input_token_cost", "cache_creation_input_token_cost",
        "cache_creation_input_token_cost_above_1hr",
    ]

    /// Reduce LiteLLM's file to the standard-tier rates of OpenAI and Anthropic
    /// chat models, or nil when nothing usable comes out.
    ///
    /// WHY nil on an empty result: a truncated or reshaped file must not become
    /// the cache. The caller keeps the previous cache on nil.
    ///
    /// Dropped on purpose: keys with "/" (cloud-hosted copies such as
    /// "azure/…"), other providers and modes, and every non-standard variant
    /// (`_batches`, `_flex`, `_priority`, `_ultrafast`, `_decisions`,
    /// `_above_12hr`). Only the exact field names below are read, so a new variant
    /// suffix is ignored, not misread.
    public static func filter(litellmJSON: Data, fetchedAt: Date, etag: String?) -> PriceBook? {
        guard let root = (try? JSONSerialization.jsonObject(with: litellmJSON)) as? [String: Any]
        else { return nil }

        var models: [String: ModelPrice] = [:]
        for (key, value) in root {
            guard !key.contains("/"),
                  let entry = value as? [String: Any],
                  let provider = entry["litellm_provider"] as? String, providers.contains(provider),
                  let mode = entry["mode"] as? String, modes.contains(mode),
                  let input = rate(entry["input_cost_per_token"]),
                  let output = rate(entry["output_cost_per_token"])
            else { continue }

            models[key] = ModelPrice(
                input: input, output: output,
                cacheRead: rate(entry["cache_read_input_token_cost"]),
                cacheWrite5m: rate(entry["cache_creation_input_token_cost"]),
                cacheWrite1h: rate(entry["cache_creation_input_token_cost_above_1hr"]),
                tiers: tiers(in: entry))
        }
        guard !models.isEmpty else { return nil }
        return PriceBook(fetchedAt: fetchedAt, etag: etag, models: models)
    }

    private static func rate(_ value: Any?) -> Double? {
        // A JSON `true` also bridges to NSNumber (as 1); reject it so a boolean
        // is never read as a rate of 1 dollar per token.
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let d = n.doubleValue
        return d.isFinite && d >= 0 ? d : nil
    }

    /// `<base>_above_<N>k_tokens` fields, grouped by N. The base is everything before
    /// the last `_above_`, so the 1-hour write tier keeps its `_above_1hr`.
    private static func tiers(in entry: [String: Any]) -> [PriceTier] {
        var byThreshold: [Int: [String: Double]] = [:]
        for (field, value) in entry {
            guard field.hasSuffix("k_tokens"),
                  let marker = field.range(of: "_above_", options: .backwards),
                  let r = rate(value)
            else { continue }
            let base = String(field[..<marker.lowerBound])
            let digits = field[marker.upperBound...].dropLast("k_tokens".count)
            guard tierBases.contains(base), !digits.isEmpty,
                  digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let thousands = Int(digits)
            else { continue }
            byThreshold[thousands * 1000, default: [:]][base] = r
        }
        return byThreshold.keys.sorted().map { threshold in
            let rates = byThreshold[threshold] ?? [:]
            return PriceTier(aboveTokens: threshold,
                             input: rates["input_cost_per_token"],
                             output: rates["output_cost_per_token"],
                             cacheRead: rates["cache_read_input_token_cost"],
                             cacheWrite5m: rates["cache_creation_input_token_cost"],
                             cacheWrite1h: rates["cache_creation_input_token_cost_above_1hr"])
        }
    }
}

// MARK: - Cost math

/// Dollar cost of one request.
///
/// - `input` is the whole prompt including `cachedInput` (the Codex log
///   convention); a caller whose log reports cache reads separately adds them in.
///   The uncached remainder bills at the input rate.
/// - Cache writes are separate from `input` and bill at their own rates.
/// - When the whole prompt (`input` plus both cache writes) exceeds a tier's
///   threshold the whole request is repriced at that tier; the highest threshold
///   passed wins. A rate the tier lacks falls back to the base rate.
/// - Missing rates fall back to the input rate (cache read, 5-minute write),
///   and the 1-hour write falls back to the 5-minute write, so an absent field
///   never makes tokens free.
public func requestCost(_ price: ModelPrice, input: Int, cachedInput: Int, output: Int,
                        cacheWrite5m: Int, cacheWrite1h: Int) -> Double {
    let prompt = input + max(0, cacheWrite5m) + max(0, cacheWrite1h)
    let tier = price.tiers.filter { prompt > $0.aboveTokens }.max { $0.aboveTokens < $1.aboveTokens }
    let inRate = tier?.input ?? price.input
    let outRate = tier?.output ?? price.output
    let readRate = tier?.cacheRead ?? price.cacheRead ?? inRate
    let write5mRate = tier?.cacheWrite5m ?? price.cacheWrite5m ?? inRate
    let write1hRate = tier?.cacheWrite1h ?? price.cacheWrite1h ?? write5mRate

    let cached = max(0, min(cachedInput, input))
    let uncached = max(0, input - cached)
    return Double(uncached) * inRate
        + Double(cached) * readRate
        + Double(max(0, output)) * outRate
        + Double(max(0, cacheWrite5m)) * write5mRate
        + Double(max(0, cacheWrite1h)) * write1hRate
}
