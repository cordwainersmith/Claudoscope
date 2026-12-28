import CryptoKit
import Foundation

enum PricingProvider: String, CaseIterable, Sendable {
    case anthropic
    case vertex
}

enum VertexRegion: String, CaseIterable, Sendable {
    case global
    case usEast5 = "us-east5"
    case europeWest1 = "europe-west1"
    case asiaSoutheast1 = "asia-southeast1"
}

struct ModelPricing: Sendable {
    let input: Double    // per MTok
    let output: Double
    let cacheRead: Double
    let cacheCreation5m: Double
    let cacheCreation1h: Double
    // USD per web_search server-tool request; 0 = not priced. Default 0 so a
    // family added to a table later is never silently billed a fee it may not incur.
    var webSearchRequestFee: Double = 0
    var isUnknown: Bool = false
    /// Set on rows written by a managed `modelPricing` override. Claude Code
    /// documents such rates as used exactly as written, with no fast-mode
    /// surcharge added on top, so `estimateCostFromTokens` skips the 2x for
    /// these rows.
    var isManagedOverride: Bool = false

    static let unknown = ModelPricing(
        input: 0, output: 0, cacheRead: 0, cacheCreation5m: 0, cacheCreation1h: 0, isUnknown: true
    )
}

struct PricingTables {
    static let anthropic: [String: ModelPricing] = [
        "fable":  ModelPricing(input: 10,    output: 50,    cacheRead: 1.00,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "fable51": ModelPricing(input: 10,   output: 50,    cacheRead: 0.25,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "fable52": ModelPricing(input: 8,    output: 40,    cacheRead: 0.20,   cacheCreation5m: 10.00,  cacheCreation1h: 16,   webSearchRequestFee: 0.01),
        "mythos": ModelPricing(input: 10,    output: 50,    cacheRead: 1.00,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "mythos51": ModelPricing(input: 10,  output: 50,    cacheRead: 0.25,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "mythos52": ModelPricing(input: 8,    output: 40,    cacheRead: 0.20,   cacheCreation5m: 10.00,  cacheCreation1h: 16,   webSearchRequestFee: 0.01),
        "opus":   ModelPricing(input: 5,     output: 25,    cacheRead: 0.50,   cacheCreation5m: 6.25,   cacheCreation1h: 10,   webSearchRequestFee: 0.01),
        "opus55": ModelPricing(input: 4,     output: 20,    cacheRead: 0.20,   cacheCreation5m: 5.00,   cacheCreation1h: 8,    webSearchRequestFee: 0.01),
        "opus56": ModelPricing(input: 4,     output: 20,    cacheRead: 0.20,   cacheCreation5m: 5.00,   cacheCreation1h: 8,    webSearchRequestFee: 0.01),
        "opus4":  ModelPricing(input: 15,    output: 75,    cacheRead: 1.50,   cacheCreation5m: 18.75,  cacheCreation1h: 30,   webSearchRequestFee: 0.01),
        "sonnet": ModelPricing(input: 3,     output: 15,    cacheRead: 0.30,   cacheCreation5m: 3.75,   cacheCreation1h: 6,    webSearchRequestFee: 0.01),
        "sonnet5": ModelPricing(input: 2,    output: 10,    cacheRead: 0.20,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "sonnet55": ModelPricing(input: 2,   output: 10,    cacheRead: 0.10,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "sonnet56": ModelPricing(input: 2,   output: 10,    cacheRead: 0.10,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "haiku":  ModelPricing(input: 1,     output: 5,     cacheRead: 0.10,   cacheCreation5m: 1.25,   cacheCreation1h: 2,    webSearchRequestFee: 0.01),
        "haiku55": ModelPricing(input: 0.10, output: 0.50,  cacheRead: 0.01,   cacheCreation5m: 0.125,  cacheCreation1h: 0.20, webSearchRequestFee: 0.01),
        "haiku55Long": ModelPricing(input: 0.50, output: 2.50, cacheRead: 0.05, cacheCreation5m: 0.625, cacheCreation1h: 1.00, webSearchRequestFee: 0.01),
        "haiku35": ModelPricing(input: 0.80, output: 4,     cacheRead: 0.08,   cacheCreation5m: 1.00,   cacheCreation1h: 1.60, webSearchRequestFee: 0.01),
        "haiku3": ModelPricing(input: 0.25,  output: 1.25,  cacheRead: 0.03,   cacheCreation5m: 0.30,   cacheCreation1h: 0.50, webSearchRequestFee: 0.01),
    ]

    static let vertexGlobal: [String: ModelPricing] = [
        // Fable and Mythos on Vertex are provisional: they assume Anthropic-mirrored
        // rates and are not yet bill-validated.
        // Opus 5.5 cache writes (1.25x / 2x input) and its Vertex rows are derived,
        // not published. Sonnet 5.5, Haiku 5.5 and Mythos 5.1 Vertex rows mirror the
        // Anthropic list price per Google's "all future models" note; Mythos 5.1's
        // availability on Vertex at all is unverified.
        "fable":  ModelPricing(input: 10,    output: 50,    cacheRead: 1.00,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "fable51": ModelPricing(input: 10,   output: 50,    cacheRead: 0.25,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "fable52": ModelPricing(input: 8,    output: 40,    cacheRead: 0.20,   cacheCreation5m: 10.00,  cacheCreation1h: 16,   webSearchRequestFee: 0.01),
        "mythos": ModelPricing(input: 10,    output: 50,    cacheRead: 1.00,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "mythos51": ModelPricing(input: 10,  output: 50,    cacheRead: 0.25,   cacheCreation5m: 12.50,  cacheCreation1h: 20,   webSearchRequestFee: 0.01),
        "mythos52": ModelPricing(input: 8,    output: 40,    cacheRead: 0.20,   cacheCreation5m: 10.00,  cacheCreation1h: 16,   webSearchRequestFee: 0.01),
        "opus":   ModelPricing(input: 5,     output: 25,    cacheRead: 0.50,   cacheCreation5m: 6.25,   cacheCreation1h: 10,   webSearchRequestFee: 0.01),
        "opus55": ModelPricing(input: 4,     output: 20,    cacheRead: 0.20,   cacheCreation5m: 5.00,   cacheCreation1h: 8,    webSearchRequestFee: 0.01),
        "opus56": ModelPricing(input: 4,     output: 20,    cacheRead: 0.20,   cacheCreation5m: 5.00,   cacheCreation1h: 8,    webSearchRequestFee: 0.01),
        "opus4":  ModelPricing(input: 15,    output: 75,    cacheRead: 1.50,   cacheCreation5m: 18.75,  cacheCreation1h: 30,   webSearchRequestFee: 0.01),
        "sonnet": ModelPricing(input: 3,     output: 15,    cacheRead: 0.30,   cacheCreation5m: 3.75,   cacheCreation1h: 6,    webSearchRequestFee: 0.01),
        "sonnet5": ModelPricing(input: 2,    output: 10,    cacheRead: 0.20,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "sonnet55": ModelPricing(input: 2,   output: 10,    cacheRead: 0.10,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "sonnet56": ModelPricing(input: 2,   output: 10,    cacheRead: 0.10,   cacheCreation5m: 2.50,   cacheCreation1h: 4,    webSearchRequestFee: 0.01),
        "haiku":  ModelPricing(input: 1,     output: 5,     cacheRead: 0.10,   cacheCreation5m: 1.25,   cacheCreation1h: 2,    webSearchRequestFee: 0.01),
        "haiku55": ModelPricing(input: 0.10, output: 0.50,  cacheRead: 0.01,   cacheCreation5m: 0.125,  cacheCreation1h: 0.20, webSearchRequestFee: 0.01),
        "haiku55Long": ModelPricing(input: 0.50, output: 2.50, cacheRead: 0.05, cacheCreation5m: 0.625, cacheCreation1h: 1.00, webSearchRequestFee: 0.01),
        "haiku35": ModelPricing(input: 0.80, output: 4,     cacheRead: 0.08,   cacheCreation5m: 1.00,   cacheCreation1h: 1.60, webSearchRequestFee: 0.01),
        "haiku3": ModelPricing(input: 0.25,  output: 1.25,  cacheRead: 0.03,   cacheCreation5m: 0.30,   cacheCreation1h: 0.50, webSearchRequestFee: 0.01),
    ]

    static let vertexRegional: [String: ModelPricing] = [
        // Fable and Mythos on Vertex are provisional: they assume Anthropic rate x1.1
        // regional and are not yet bill-validated. Opus 5.5 is derived the same way.
        "fable":  ModelPricing(input: 11,    output: 55,     cacheRead: 1.10,   cacheCreation5m: 13.75,   cacheCreation1h: 22,   webSearchRequestFee: 0.011),
        "fable51": ModelPricing(input: 11,   output: 55,     cacheRead: 0.275,  cacheCreation5m: 13.75,   cacheCreation1h: 22,   webSearchRequestFee: 0.011),
        "fable52": ModelPricing(input: 8.80, output: 44,     cacheRead: 0.22,   cacheCreation5m: 11.00,   cacheCreation1h: 17.60, webSearchRequestFee: 0.011),
        "mythos": ModelPricing(input: 11,    output: 55,     cacheRead: 1.10,   cacheCreation5m: 13.75,   cacheCreation1h: 22,   webSearchRequestFee: 0.011),
        "mythos51": ModelPricing(input: 11,  output: 55,     cacheRead: 0.275,  cacheCreation5m: 13.75,   cacheCreation1h: 22,   webSearchRequestFee: 0.011),
        "mythos52": ModelPricing(input: 8.80, output: 44,     cacheRead: 0.22,   cacheCreation5m: 11.00,   cacheCreation1h: 17.60, webSearchRequestFee: 0.011),
        "opus":   ModelPricing(input: 5.50,  output: 27.50,  cacheRead: 0.55,   cacheCreation5m: 6.875,   cacheCreation1h: 11,   webSearchRequestFee: 0.011),
        "opus55": ModelPricing(input: 4.40,  output: 22,     cacheRead: 0.22,   cacheCreation5m: 5.50,    cacheCreation1h: 8.80, webSearchRequestFee: 0.011),
        "opus56": ModelPricing(input: 4.40,  output: 22,     cacheRead: 0.22,   cacheCreation5m: 5.50,    cacheCreation1h: 8.80, webSearchRequestFee: 0.011),
        "opus4":  ModelPricing(input: 16.50, output: 82.50,  cacheRead: 1.65,   cacheCreation5m: 20.625,  cacheCreation1h: 33,   webSearchRequestFee: 0.011),
        "sonnet": ModelPricing(input: 3.30,  output: 16.50,  cacheRead: 0.33,   cacheCreation5m: 4.125,   cacheCreation1h: 6.60, webSearchRequestFee: 0.011),
        "sonnet5": ModelPricing(input: 2.20, output: 11,     cacheRead: 0.22,   cacheCreation5m: 2.75,    cacheCreation1h: 4.40, webSearchRequestFee: 0.011),
        "sonnet55": ModelPricing(input: 2.20, output: 11,    cacheRead: 0.11,   cacheCreation5m: 2.75,    cacheCreation1h: 4.40, webSearchRequestFee: 0.011),
        "sonnet56": ModelPricing(input: 2.20, output: 11,    cacheRead: 0.11,   cacheCreation5m: 2.75,    cacheCreation1h: 4.40, webSearchRequestFee: 0.011),
        "haiku":  ModelPricing(input: 1.10,  output: 5.50,   cacheRead: 0.11,   cacheCreation5m: 1.375,   cacheCreation1h: 2.20, webSearchRequestFee: 0.011),
        "haiku55": ModelPricing(input: 0.11, output: 0.55,   cacheRead: 0.011,  cacheCreation5m: 0.1375,  cacheCreation1h: 0.22, webSearchRequestFee: 0.011),
        "haiku55Long": ModelPricing(input: 0.55, output: 2.75, cacheRead: 0.055, cacheCreation5m: 0.6875, cacheCreation1h: 1.10, webSearchRequestFee: 0.011),
        "haiku35": ModelPricing(input: 0.88, output: 4.40,   cacheRead: 0.088,  cacheCreation5m: 1.10,    cacheCreation1h: 1.76, webSearchRequestFee: 0.011),
        "haiku3": ModelPricing(input: 0.275, output: 1.375,  cacheRead: 0.033,  cacheCreation5m: 0.33,    cacheCreation1h: 0.55, webSearchRequestFee: 0.011),
    ]

    static func table(provider: PricingProvider, region: VertexRegion) -> [String: ModelPricing] {
        switch provider {
        case .anthropic: return anthropic
        case .vertex:
            return region == .global ? vertexGlobal : vertexRegional
        }
    }

    /// Invalidation key for the persistent summary cache. Cost is baked into
    /// cached summaries, so the key must change whenever anything that feeds
    /// `estimateCostFromTokens` changes: provider/region selection, any rate
    /// in the selected table, or the fast-mode multiplier. Hashing the rates
    /// makes hardcoded table edits self-invalidating with no manual bump.
    static func cacheKey(provider: PricingProvider, region: VertexRegion) -> String {
        let hash = tableHash(table(provider: provider, region: region))
        return "\(provider.rawValue)|\(region.rawValue)|\(hash)"
    }

    /// SHA256 over a canonical serialization of the table plus the fast-mode
    /// multiplier and the dated-rate windows. Internal (not private) so tests can
    /// hash synthetic tables; `fastMultiplier` and `rateWindows` are parameterized
    /// for the same reason. The windows are included so that opening or moving one —
    /// which changes cost without touching any rate — still invalidates the cache.
    static func tableHash(
        _ table: [String: ModelPricing],
        fastMultiplier: Double = fastModeRateMultiplier,
        rateWindows: String = datedRateWindowFingerprint
    ) -> String {
        var canonical = ""
        for key in table.keys.sorted() {
            let p = table[key]!
            canonical += "\(key):\(p.input),\(p.output),\(p.cacheRead),\(p.cacheCreation5m),\(p.cacheCreation1h),\(p.webSearchRequestFee),\(p.isManagedOverride);"
        }
        canonical += "fast:\(fastMultiplier)|windows:\(rateWindows)"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Model generations that billed at the pre-4.5 rate. Closed lists rather than a
/// version comparison: an id nobody anticipated prices at the current rate instead
/// of inheriting the 3x legacy one, which is how claude-opus-5 was mispriced.
private let legacyOpusMarkers = ["claude-3-opus", "opus-4-0", "opus-4-1"]
private let legacyHaikuMarkers = ["claude-3-haiku", "claude-3-5-haiku"]

/// Ids that bill at their own rate rather than their family's standard row, as
/// (id marker, pricing-table key) pairs. Sonnet 5 is $2/$10 against Sonnet 4.5/4.6's
/// $3/$15; Haiku 3.5 is $0.80/$4 against Haiku 3's $0.25/$1.25. Both are permanent
/// rate differences, not dated windows: Anthropic cancelled the 2026-09-01 increase
/// that would have moved Sonnet 5 onto the standard row. Fable 5.1 keeps Fable 5's
/// $10/$50 input/output but drops cache reads to $0.25/MTok against Fable 5's $1.00.
/// Fable 5.2 is $8/$40 with $0.20 cache reads against Fable 5's $10/$50.
/// Opus 5.5 is $4/$20 (cache reads $0.20) against Opus 5's $5/$25. Sonnet 5.5 keeps
/// Sonnet 5's $2/$10 but halves cache reads to $0.10; Mythos 5.1 keeps Mythos 5's
/// $10/$50 with $0.25 cache reads; Haiku 5.5 is $0.10/$0.50 against Haiku 4.5's $1/$5.
/// Opus 5.6 and Sonnet 5.6 list at the 5.5 rates, and Mythos 5.2 at Fable 5.2's, but
/// each has its own row so a managed override for one id never reprices the other.
///
/// Matching is substring, first hit wins, so a more specific marker must precede any
/// marker it contains: "sonnet-5-5" and "sonnet-5-6" before "sonnet-5", or they would
/// silently bill Sonnet 5's cache-read rate.
private let rateSplitMarkers: [(marker: String, key: String)] = [
    ("haiku-5-5", "haiku55"),
    ("sonnet-5-5", "sonnet55"),
    ("sonnet-5-6", "sonnet56"),
    ("mythos-5-1", "mythos51"),
    ("mythos-5-2", "mythos52"),
    ("sonnet-5", "sonnet5"),
    ("claude-3-5-haiku", "haiku35"),
    ("fable-5-1", "fable51"),
    ("fable-5-2", "fable52"),
    ("opus-5-5", "opus55"),
    ("opus-5-6", "opus56"),
]

/// Haiku 5.5 is the one current model with a prompt-length tier: requests over this
/// many tokens (input plus cache reads plus cache writes) bill at the `haiku55Long`
/// row, 5x the base rate. Every other model is flat across its whole window.
let haiku55LongPromptThreshold = 100_000
private let promptTieredKeys: [String: String] = ["haiku55": "haiku55Long"]

/// Canonical fingerprint of the dated rate windows in force, hashed into the cache
/// key. No window is open today. It stays in the key because opening or moving one
/// changes cost without touching a single rate, and cached summaries bake in cost.
let datedRateWindowFingerprint = ""

private func matchesAny(_ model: String, _ markers: [String]) -> Bool {
    markers.contains { model.contains($0) }
}

/// The family is a display label, a persisted per-day map key, and an analytics
/// aggregation key as well as a pricing lookup. Do NOT split it to express a rate
/// difference: that would surface in the UI and permanently fork one model's rows
/// in every breakdown. Rate-only distinctions belong in `pricingKey` below.
func getModelFamily(_ model: String?) -> String {
    guard let model = model?.lowercased() else { return "unknown" }
    if model.contains("fable") { return "fable" }
    if model.contains("mythos") { return "mythos" }
    if model.contains("opus") {
        return matchesAny(model, legacyOpusMarkers) ? "opus4" : "opus"
    }
    if model.contains("haiku") {
        return matchesAny(model, legacyHaikuMarkers) ? "haiku3" : "haiku"
    }
    if model.contains("sonnet") { return "sonnet" }
    return "unknown"
}

/// Table row for a model on a given LOCAL day ("YYYY-MM-DD"). Usually the family,
/// but an id with its own rate resolves to its own row. The only place "sonnet5"
/// and "haiku35" are produced — they never escape this file.
///
/// `day` is unused while no dated window is open. It stays in the signature (and
/// threaded through the callers) because the per-message date is the input a dated
/// rate needs, and retrofitting it costs far more than carrying it.
private func pricingKey(_ model: String?, on day: String) -> String {
    guard let model = model?.lowercased() else { return getModelFamily(nil) }
    for split in rateSplitMarkers where model.contains(split.marker) {
        return split.key
    }
    return getModelFamily(model)
}

/// Reserved key prefix for managed exact-model-id override rows carried inside
/// an otherwise family-keyed table. Not a legal family or rate key, so it can
/// never collide with one.
let managedExactKeyPrefix = "@id:"

/// Suffix on an exact-id row holding that override's `longPrompt` rates.
let managedLongPromptSuffix = "#long"

/// `day` is the LOCAL calendar day of the message being priced, so historical
/// cost stays fixed as dated rate windows open and close.
///
/// An exact managed override for this model id wins over its family row. That
/// is the only way to express the documented precedence rule — a contracted
/// rate for one dated snapshot alongside a different rate for the model in
/// general — in a table that is otherwise keyed by family.
///
/// `promptTokens` is the size of the request (input plus cache reads plus cache
/// writes). It only matters for a model with a prompt-length tier (Haiku 5.5 today);
/// callers without per-message usage leave it at 0 and get the base row.
/// A model id with its provider spelling removed, so the id a client asked for
/// can be compared with the id that answered: lowercased, a trailing context
/// tag like `[1m]` dropped, Vertex's `@` turned into `-`, and a trailing
/// `-YYYYMMDD` snapshot date dropped.
func canonicalModelId(_ id: String) -> String {
    var s = id.lowercased().trimmingCharacters(in: .whitespaces)
    if s.hasSuffix("]"), let open = s.lastIndex(of: "[") {
        s = String(s[..<open])
    }
    s = s.replacingOccurrences(of: "@", with: "-")
    if let range = s.range(of: "-[0-9]{8}$", options: .regularExpression) {
        s.removeSubrange(range)
    }
    return s
}

func getModelPricing(
    _ model: String?,
    table: [String: ModelPricing],
    on day: String,
    promptTokens: Int = 0
) -> ModelPricing {
    if let id = model?.lowercased(), let exact = table[managedExactKeyPrefix + id] {
        if promptTokens > haiku55LongPromptThreshold,
           let long = table[managedExactKeyPrefix + id + managedLongPromptSuffix] {
            return long
        }
        return exact
    }
    var key = pricingKey(model, on: day)
    if promptTokens > haiku55LongPromptThreshold, let long = promptTieredKeys[key] {
        key = long
    }
    return table[key] ?? .unknown
}

/// Fast-mode billing multiplier. Confirmed against the published pricing page:
/// Opus 5 / Opus 4.8 fast mode is $10/$50 against a $5/$25 standard rate, exactly
/// 2x, and prompt-caching multipliers stack *on top of* fast-mode pricing — which
/// is why this multiplies the whole cost, cache tokens included. Applied only when
/// a record's `speed` field is non-standard (see SessionParser).
let fastModeRateMultiplier: Double = 2.0

func estimateCostFromTokens(
    model: String?,
    inputTokens: Int,
    outputTokens: Int,
    cacheReadTokens: Int,
    cacheCreation5mTokens: Int,
    cacheCreation1hTokens: Int,
    table: [String: ModelPricing],
    on day: String,
    speedMultiplier: Double = 1.0
) -> Double {
    let promptTokens = inputTokens + cacheReadTokens + cacheCreation5mTokens + cacheCreation1hTokens
    let p = getModelPricing(model, table: table, on: day, promptTokens: promptTokens)
    let base = (Double(inputTokens) / 1e6) * p.input
         + (Double(outputTokens) / 1e6) * p.output
         + (Double(cacheReadTokens) / 1e6) * p.cacheRead
         + (Double(cacheCreation5mTokens) / 1e6) * p.cacheCreation5m
         + (Double(cacheCreation1hTokens) / 1e6) * p.cacheCreation1h
    // A contracted rate is the rate: Claude Code does not add the fast-mode
    // surcharge on top of a managed override row, so neither do we.
    return base * (p.isManagedOverride ? 1.0 : speedMultiplier)
}

/// Flat web-search request fee for a table. Uniform across families by
/// construction (all rows carry the same fee), so this returns the max priced
/// value; 0 if no family in the table is priced. The web-search count comes
/// from ToolUseResultRaw.searchCount, not from token usage, so the fee is added
/// separately from estimateCostFromTokens.
func webSearchFee(table: [String: ModelPricing]) -> Double {
    table.values.map(\.webSearchRequestFee).max() ?? 0
}

// MARK: - Managed contracted rates (Claude Code 2.1.243 `modelPricing`)

/// One set of contracted rates, USD per million tokens. `cacheWrite` covers
/// both write tiers; since 2.1.334 `cacheWrite5m` and `cacheWrite1h` can set
/// them separately, each falling back to `cacheWrite` when absent.
struct ManagedRates: Sendable, Equatable {
    let input: Double
    let output: Double
    let cacheRead: Double
    let cacheWrite5m: Double
    let cacheWrite1h: Double

    /// Claude Code validates each rate to 0...10000 and drops rows it cannot
    /// parse, keeping the rest. Mirrored here so a typo in one row does not
    /// silently reprice everything else. A tier key that is present but
    /// invalid drops the row rather than falling back to `cacheWrite`.
    static func parse(_ raw: Any?) -> ManagedRates? {
        guard let dict = raw as? [String: Any] else { return nil }
        var invalid = false
        func rate(_ key: String) -> Double? {
            guard let value = dict[key] else { return nil }
            guard let n = value as? NSNumber, n.doubleValue.isFinite, (0...10_000).contains(n.doubleValue) else {
                invalid = true
                return nil
            }
            return n.doubleValue
        }
        let input = rate("input")
        let output = rate("output")
        let cacheRead = rate("cacheRead")
        let cacheWrite = rate("cacheWrite")
        let write5m = rate("cacheWrite5m") ?? cacheWrite
        let write1h = rate("cacheWrite1h") ?? cacheWrite
        guard !invalid, let input, let output, let cacheRead, let write5m, let write1h else { return nil }
        return ManagedRates(input: input, output: output, cacheRead: cacheRead,
                            cacheWrite5m: write5m, cacheWrite1h: write1h)
    }
}

/// One contracted rate row. `longPrompt` (2.1.334, Haiku 5.5) prices requests
/// over the long-prompt threshold; without it the row is flat across sizes.
struct ManagedRateRow: Sendable, Equatable {
    let rates: ManagedRates
    var longPrompt: ManagedRates? = nil

    static func parse(_ raw: Any?) -> ManagedRateRow? {
        guard let rates = ManagedRates.parse(raw) else { return nil }
        let long = (raw as? [String: Any])?["longPrompt"]
        return ManagedRateRow(rates: rates, longPrompt: ManagedRates.parse(long))
    }
}

/// The `modelPricing` block from managed settings: an organization's contracted
/// rates, which Claude Code reports instead of list price.
///
/// Managed scope only. Claude Code ignores this key in user, project and local
/// settings, so Claudoscope reads it from the same single managed source and
/// nowhere else.
struct ManagedPricingOverride: Sendable, Equatable {
    /// Scales every computed cost, whether or not an `overrides` row covers the
    /// model. Valid in (0, 10]: below 1 a discount, above 1 a markup; nil when
    /// absent or out of range.
    let multiplier: Double?
    /// Keyed by model id exactly as written, lowercased.
    let overrides: [String: ManagedRateRow]

    static let none = ManagedPricingOverride(multiplier: nil, overrides: [:])
    var isEmpty: Bool { multiplier == nil && overrides.isEmpty }

    /// Parses `modelPricing` out of an already-deserialized settings dict.
    /// Returns `.none` rather than nil when the key is absent, so callers have
    /// one shape to handle.
    static func parse(managedSettings: [String: Any]) -> ManagedPricingOverride {
        guard let block = managedSettings["modelPricing"] as? [String: Any] else { return .none }

        var multiplier: Double? = nil
        if let n = block["multiplier"] as? NSNumber {
            let v = n.doubleValue
            if v.isFinite, v > 0, v <= 10 { multiplier = v }
        }

        var rows: [String: ManagedRateRow] = [:]
        if let raw = block["overrides"] as? [String: Any] {
            for (key, value) in raw {
                guard let row = ManagedRateRow.parse(value) else { continue }
                rows[key.lowercased()] = row
            }
        }
        return ManagedPricingOverride(multiplier: multiplier, overrides: rows)
    }
}

extension PricingTables {
    /// The app-wide rate table: the built-in provider/region table with any
    /// managed `modelPricing` applied. The single resolution point, so no cost
    /// call site has to know overrides exist.
    ///
    /// Each override is written twice: once under `@id:<model>` so it wins for
    /// that exact id, and once over the family row it resolves to, so dated
    /// snapshots and provider-prefixed ids of a built-in model inherit it.
    /// The multiplier is applied last, to every row and to the web-search fee.
    static func resolvedTable(
        provider: PricingProvider,
        region: VertexRegion,
        managed: ManagedPricingOverride? = nil
    ) -> [String: ModelPricing] {
        var table = self.table(provider: provider, region: region)
        guard let managed, !managed.isEmpty else { return table }

        // The fee is uniform across a table by construction. Carry it onto
        // override rows so an `@id:` hit does not silently stop billing
        // web searches.
        let fee = webSearchFee(table: table)

        func pricing(_ rates: ManagedRates) -> ModelPricing {
            ModelPricing(
                input: rates.input,
                output: rates.output,
                cacheRead: rates.cacheRead,
                cacheCreation5m: rates.cacheWrite5m,
                cacheCreation1h: rates.cacheWrite1h,
                webSearchRequestFee: fee,
                isUnknown: false,
                isManagedOverride: true
            )
        }

        for (modelId, row) in managed.overrides {
            let priced = pricing(row.rates)
            let longPriced = row.longPrompt.map(pricing)
            table[managedExactKeyPrefix + modelId] = priced
            // Only widen to the family row for an id the pricing engine
            // actually recognizes. A key that resolves to "unknown" would
            // otherwise install itself as the rate for EVERY unrecognized
            // model, silently repricing them and defeating the unpriced-model
            // notice in Analytics. Such a key applies to itself alone.
            let family = rateKey(for: modelId)
            if let longPriced, promptTieredKeys[family] != nil {
                table[managedExactKeyPrefix + modelId + managedLongPromptSuffix] = longPriced
            }
            if looksLikeBuiltInModelId(modelId), family != getModelFamily(nil) {
                table[family] = priced
                // Without its own longPrompt rates a contracted row is flat, so
                // it covers the long-prompt tier too.
                if let long = promptTieredKeys[family] { table[long] = longPriced ?? priced }
            }
        }

        if let m = managed.multiplier {
            for (key, p) in table {
                table[key] = ModelPricing(
                    input: p.input * m,
                    output: p.output * m,
                    cacheRead: p.cacheRead * m,
                    cacheCreation5m: p.cacheCreation5m * m,
                    cacheCreation1h: p.cacheCreation1h * m,
                    webSearchRequestFee: p.webSearchRequestFee * m,
                    isUnknown: p.isUnknown,
                    isManagedOverride: p.isManagedOverride
                )
            }
        }
        return table
    }

    /// The family/rate row a model id bills against. Wraps the private
    /// `pricingKey` so the override merge resolves keys exactly the way the
    /// cost engine does; merging by raw model id would silently no-op.
    static func rateKey(for modelId: String) -> String {
        pricingKey(modelId, on: "")
    }

    /// Whether an override key names a built-in model rather than one specific
    /// snapshot or a gateway alias, and so should also replace its family row.
    ///
    /// A closed, conservative rule in the spirit of `legacyOpusMarkers`: a
    /// dated snapshot (`-20260115`) or a namespaced gateway id (containing `/`
    /// or `:`) applies only to itself. Misclassifying fails safe, because the
    /// key still applies to itself through its `@id:` row either way.
    static func looksLikeBuiltInModelId(_ id: String) -> Bool {
        if id.contains("/") || id.contains(":") { return false }
        if id.range(of: "-[0-9]{8}$", options: .regularExpression) != nil { return false }
        return true
    }

    /// Invalidation key over the RESOLVED table, so adding, editing or removing
    /// a managed override all change the key and wipe the cost baked into
    /// cached summaries. With no override the resolved table is identical to
    /// the built-in one, so the key is unchanged from before this feature.
    static func cacheKey(
        provider: PricingProvider,
        region: VertexRegion,
        managed: ManagedPricingOverride?
    ) -> String {
        let hash = tableHash(resolvedTable(provider: provider, region: region, managed: managed))
        return "\(provider.rawValue)|\(region.rawValue)|\(hash)"
    }
}
