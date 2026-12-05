import Foundation

/// A "Mixed for you" card beside its English title, which says what kind of
/// mix it is in every language (KeyedMix).
struct KeyedMix {
    var item: ShelfItem
    var englishTitle: String
}

/// One mood's mixes: its Supermix first, then the numbered ones (MoodMixes).
struct MoodMixes {
    /// The mood's English name, lower-case: stable across languages.
    var key: String
    /// The heading, in the language the mixes are shown in.
    var name: String
    var items: [ShelfItem]
}

/// The mixes sorted into the Radio page's three kinds (MixSections).
struct MixSections {
    var stations: [ShelfItem]
    var yours: [ShelfItem]
    var moods: [MoodMixes]

    var isEmpty: Bool { stations.isEmpty && yours.isEmpty && moods.isEmpty }

    /// The named mixes' English titles, lower-case, in the order the tiles show them.
    static let signatureMixes = ["my supermix", "discover mix", "new release mix", "replay mix", "archive mix", "liked music"]

    /// Sorted by each card's English title (groupMixes): the named mixes become
    /// the tiles, a mood's Supermix and numbered mixes gather under the mood in
    /// the order the page first names it, and everything else is the
    /// listener's own My Mixes.
    static func group(_ mixes: [KeyedMix]) -> MixSections {
        var seen = Set<String>()
        let unique = mixes.filter { seen.insert($0.item.browseId ?? $0.item.title).inserted }
        var stations: [(Int, ShelfItem)] = []
        var yours: [ShelfItem] = []
        var moodOrder: [String] = []
        var moods: [String: (name: String, members: [(Int, ShelfItem)])] = [:]
        func addMood(_ name: String, _ order: Int, _ item: ShelfItem) {
            let key = name.lowercased()
            if moods[key] == nil { moods[key] = (name, []); moodOrder.append(key) }
            moods[key]?.members.append((order, item))
        }
        for mix in unique {
            let key = mix.englishTitle.trimmingCharacters(in: .whitespaces)
            if let rank = signatureMixes.firstIndex(of: key.lowercased()) {
                stations.append((rank, mix.item))
            } else if let name = capture(#"^(.+?)\s+supermix$"#, key)?.first {
                addMood(name, 0, mix.item)
            } else if let parts = capture(#"^(.+?)\s+mix\s*(\d+)$"#, key), parts.count == 2,
                      parts[0].caseInsensitiveCompare("My") != .orderedSame, let number = Int(parts[1]) {
                addMood(parts[0], number, mix.item)
            } else {
                yours.append(mix.item)
            }
        }
        var english: [String: String] = [:]
        for mix in unique { english[mix.item.browseId ?? mix.item.title] = mix.englishTitle.trimmingCharacters(in: .whitespaces) }
        return MixSections(
            stations: stations.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1),
            yours: yours,
            moods: moodOrder.compactMap { key in
                guard let entry = moods[key] else { return nil }
                let sorted = entry.members.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element)
                return MoodMixes(key: key, name: heading(entry.name, sorted, english), items: sorted.map(\.1))
            }
        )
    }

    /// A mood row's heading in the language its mixes are shown in (moodHeading):
    /// the mood's own name in English, otherwise what the numbered mixes' shown
    /// titles have in common up to the number.
    static func heading(_ englishName: String, _ members: [(Int, ShelfItem)], _ english: [String: String]) -> String {
        let inEnglish = members.allSatisfy { $0.1.title.trimmingCharacters(in: .whitespaces) == english[$0.1.browseId ?? $0.1.title] }
        if inEnglish { return englishName }
        let numbered = members.filter { $0.0 > 0 }.map { $0.1.title.trimmingCharacters(in: .whitespaces) }
        var heading: String
        if numbered.count >= 2 {
            heading = numbered.dropFirst().reduce(numbered[0]) { common, title in
                String(zip(common, title).prefix { pair in pair.0 == pair.1 }.map { pair in pair.0 })
            }
        } else if numbered.count == 1 {
            heading = numbered[0]
        } else {
            heading = members.first?.1.title.trimmingCharacters(in: .whitespaces) ?? ""
        }
        while let last = heading.last, !last.isLetter { heading.removeLast() }
        if heading.count >= 2 { return heading }
        return members.first?.1.title.trimmingCharacters(in: .whitespaces) ?? englishName
    }

    private static func capture(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
}
