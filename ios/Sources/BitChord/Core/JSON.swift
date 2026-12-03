import Foundation

/// YouTube's InnerTube answers are deeply nested, loosely typed JSON. They are
/// read through these small accessors rather than Codable models, which would
/// break every time YouTube renames a wrapper.
typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func o(_ key: String) -> JSON? { self[key] as? JSON }

    func a(_ key: String) -> [JSON] {
        (self[key] as? [Any])?.compactMap { $0 as? JSON } ?? []
    }

    func s(_ key: String) -> String? { self[key] as? String }

    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }

    /// The text of a `{ runs: [...] }` or `{ simpleText: ... }` object.
    var runsText: String {
        let runs = a("runs")
        if !runs.isEmpty { return runs.compactMap { $0.s("text") }.joined() }
        return s("simpleText") ?? ""
    }

    /// The `browseId` a run or renderer navigates to, if any.
    var browseId: String? { o("navigationEndpoint")?.o("browseEndpoint")?.s("browseId") }
}

enum JSONWalk {
    /// Every object found under a key called `name`, depth-first, in array order.
    /// Does not descend into a match, nor into any key listed in `skipping`.
    static func collect(_ root: Any, _ name: String, skipping: Set<String> = []) -> [JSON] {
        var out: [JSON] = []
        func walk(_ node: Any) {
            if let dict = node as? JSON {
                if let hit = dict[name] as? JSON {
                    out.append(hit)
                }
                for (key, value) in dict where key != name && !skipping.contains(key) {
                    walk(value)
                }
            } else if let array = node as? [Any] {
                for element in array { walk(element) }
            }
        }
        walk(root)
        return out
    }

    /// Like `collect`, for several renderer names at once, keeping document order
    /// between them (as long as they are siblings in arrays, which they are).
    static func collectAny(_ root: Any, _ names: Set<String>) -> [(String, JSON)] {
        var out: [(String, JSON)] = []
        func walk(_ node: Any) {
            if let dict = node as? JSON {
                if let match = dict.first(where: { names.contains($0.key) && $0.value is JSON }),
                   let hit = match.value as? JSON {
                    out.append((match.key, hit))
                    return
                }
                for (_, value) in dict { walk(value) }
            } else if let array = node as? [Any] {
                for element in array { walk(element) }
            }
        }
        walk(root)
        return out
    }
}
