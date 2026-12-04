import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A handwritten signature for an artist (ArtistSignature.kt), from an
/// artist-signature API the user points the app at. Second to Apple's title
/// logo: drawn only where Apple has none.
struct ArtistSignature: Hashable {
    var imageURL: URL
    /// Width over height, to size it before it decodes.
    var aspect: Double
    /// Lowercased asset format ("svg", "png"…), "" when unknown.
    var format: String

    var isVector: Bool { format == "svg" }
}

/// The lookup (ArtistSignatureRepository): `base/v1/signatures?artist=…`,
/// kept per name and base; a failed request is not remembered, a "none" is.
enum ArtistSignatures {
    static let maxBaseLength = 500
    private static let cacheSize = 64

    private struct Store {
        var entries: [String: ArtistSignature?] = [:]
        var order: [String] = []
    }

    private static let store = Locked(Store())

    /// Trimmed, without a trailing slash.
    static func normalizeBase(_ raw: String) -> String {
        var base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        return String(base.prefix(maxBaseLength))
    }

    /// Only http(s) is ever asked.
    static func isValidBase(_ raw: String) -> Bool {
        let base = normalizeBase(raw)
        return base.hasPrefix("http://") || base.hasPrefix("https://")
    }

    /// The base to ask, or nil when the provider is off or unset.
    static func effectiveBase(enabled: Bool, base: String) -> String? {
        guard enabled else { return nil }
        let normalized = normalizeBase(base)
        return isValidBase(normalized) ? normalized : nil
    }

    /// Case, accents and punctuation don't identify an artist.
    static func key(_ name: String, base: String) -> String? {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return folded.isEmpty ? nil : normalizeBase(base) + "\n" + folded
    }

    /// The best signature in an answer, or nil (an ambiguous name answers
    /// `matches[]` rather than a guess). Ranked as the server's own best():
    /// licence, then SVG, then verification, then a panoramic strip; size
    /// breaks ties.
    static func parse(_ data: Data) -> ArtistSignature? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? JSON else { return nil }
        guard let signatures = root["signatures"] as? [Any] else { return nil }
        var best: ArtistSignature?
        var bestScore = Int.min
        var bestArea = -1
        for case let sig as JSON in signatures {
            guard let raw = url(sig), let url = URL(string: raw) else { continue }
            let format = self.format(sig, url: raw)
            let aspect = self.aspect(sig)
            let score = rank(sig, format: format, aspect: aspect)
            let area = self.area(sig)
            if best == nil || score > bestScore || (score == bestScore && area > bestArea) {
                bestScore = score
                bestArea = area
                best = ArtistSignature(imageURL: url, aspect: aspect, format: format)
            }
        }
        return best
    }

    private static func url(_ sig: JSON) -> String? {
        let candidates = [sig.o("asset")?.s("url"), sig.s("asset"), sig.s("url"), sig.s("original_url"), sig.s("originalUrl")]
        return candidates.compactMap { $0 }.first { $0.hasPrefix("http") }
    }

    private static func format(_ sig: JSON, url: String) -> String {
        if let format = sig.o("asset")?.s("format")?.lowercased(), !format.trimmingCharacters(in: .whitespaces).isEmpty { return format }
        if let format = sig.s("format")?.lowercased(), !format.trimmingCharacters(in: .whitespaces).isEmpty { return format }
        let path = url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? url
        guard let dot = path.lastIndex(of: "."), !path[dot...].contains("/") else { return "" }
        return String(path[path.index(after: dot)...]).lowercased()
    }

    private static func dimension(_ sig: JSON, _ name: String) -> Int? {
        if let value = sig.int(name), value > 0 { return value }
        if let value = sig.o("asset")?.int(name), value > 0 { return value }
        return nil
    }

    private static func aspect(_ sig: JSON) -> Double {
        guard let width = dimension(sig, "width"), let height = dimension(sig, "height") else { return 2.5 }
        return Double(width) / Double(height)
    }

    private static func area(_ sig: JSON) -> Int {
        guard let width = dimension(sig, "width"), let height = dimension(sig, "height") else { return 0 }
        return width * height
    }

    private static func rank(_ sig: JSON, format: String, aspect: Double) -> Int {
        let license: Int
        switch sig.o("license")?.s("status")?.lowercased() ?? "" {
        case "known": license = 2
        case "requires_review": license = 1
        default: license = 0
        }
        let formatScore = format == "svg" ? 2 : (format == "png" ? 1 : 0)
        let verification: Int
        switch sig.s("verification")?.lowercased() ?? "" {
        case "artist_verified": verification = 3
        case "verified": verification = 2
        case "unverified": verification = 1
        default: verification = 0
        }
        return license * 1000 + formatScore * 100 + verification * 10 + (aspect >= 1.4 ? 1 : 0)
    }

    /// What is known for `name`, without asking.
    static func cached(_ name: String, base: String) -> ArtistSignature? {
        guard let key = key(name, base: base) else { return nil }
        return store.withLock { $0.entries[key] ?? nil }
    }

    /// The signature for `name`, or nil. Never throws; a failed request is
    /// asked again next time, an answer is kept.
    static func signature(for name: String, base: String) async -> ArtistSignature? {
        guard let key = key(name, base: base) else { return nil }
        if let known = store.withLock({ $0.entries[key] }) { return known }
        var components = URLComponents(string: normalizeBase(base) + "/v1/signatures")
        components?.queryItems = [URLQueryItem(name: "artist", value: name)]
        guard let url = components?.url else { return nil }
        let answer = try? await URLSession.shared.data(from: url)
        guard let answer, let http = answer.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let found = parse(answer.0)
        store.withLock { store in
            if store.entries[key] == nil { store.order.append(key) }
            store.entries[key] = .some(found)
            while store.order.count > cacheSize {
                let oldest = store.order.removeFirst()
                store.entries[oldest] = nil
            }
        }
        return found
    }

    /// Forgets every answer, after the base changes.
    static func clear() {
        store.withLock { $0 = Store() }
    }

    /// True when `GET base/v1/health` answers 2xx.
    static func checkHealth(_ base: String) async -> Bool {
        let normalized = normalizeBase(base)
        guard isValidBase(normalized), let url = URL(string: normalized + "/v1/health") else { return false }
        let answer = try? await URLSession.shared.data(from: url)
        guard let answer, let http = answer.1 as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }
}
