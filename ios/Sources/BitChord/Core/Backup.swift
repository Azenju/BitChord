import Foundation

/// "Exporter les données" / "Importer des données" (Backup.kt): the settings
/// and the listening history in one JSON file. A file from a newer schema is
/// refused rather than partly read.
enum Backup {
    static let appTag = "BitChord"
    static let schemaVersion = 1

    /// The settings that travel: what this app keeps under these prefixes.
    static let prefixes = ["content.", "player.", "audio.", "queue.", "canvas.", "lyrics.", "detail.", "video.", "appearance.", "local.", "performance.", "replay."]

    struct File: Codable, Equatable {
        var app = Backup.appTag
        var version = Backup.schemaVersion
        var versionName = ""
        var exportedAt = ""
        var settings: [String: PrefValue] = [:]
        var listening: [ListenBucket] = []
    }

    /// One preference with the type it is restored as; numbers go out as strings.
    struct PrefValue: Codable, Equatable {
        var type: String
        var value: String? = nil
        var values: [String] = []

        static func of(_ value: Any) -> PrefValue? {
            if let number = value as? NSNumber {
                // A stored Bool is a char-typed number; a whole number an integer.
                switch String(cString: number.objCType) {
                case "c", "B": return PrefValue(type: "boolean", value: String(number.boolValue))
                case "f", "d": return PrefValue(type: "float", value: String(number.doubleValue))
                default: return PrefValue(type: "int", value: String(number.intValue))
                }
            }
            switch value {
            case let string as String: return PrefValue(type: "string", value: string)
            case let strings as [String]: return PrefValue(type: "string_set", values: strings)
            default: return nil
            }
        }

        var decoded: Any? {
            switch type {
            case "boolean": return value.flatMap { Bool($0) }
            case "int", "long": return value.flatMap { Int($0) }
            case "float": return value.flatMap { Double($0) }
            case "string": return value
            case "string_set": return values
            default: return nil
            }
        }
    }

    enum Failure: Error, LocalizedError {
        case notBitChord, newerVersion
        var errorDescription: String? {
            switch self {
            case .notBitChord: return "Ce fichier n'est pas une sauvegarde BitChord."
            case .newerVersion: return "Cette sauvegarde vient d'une version plus récente de BitChord."
            }
        }
    }

    static func export(defaults: UserDefaults = .standard, stats: ListeningStats = .shared, versionName: String = "") -> Data {
        var settings: [String: PrefValue] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where prefixes.contains(where: key.hasPrefix) {
            if let pref = PrefValue.of(value) { settings[key] = pref }
        }
        let formatter = ISO8601DateFormatter()
        let file = File(versionName: versionName, exportedAt: formatter.string(from: Date()),
                        settings: settings, listening: stats.exportAll())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(file)) ?? Data()
    }

    /// Replaces the settings and the history on this device. Returns how many
    /// months and settings came in.
    @discardableResult
    static func restore(_ data: Data, defaults: UserDefaults = .standard, stats: ListeningStats = .shared) throws -> (months: Int, settings: Int) {
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.app == appTag else { throw Failure.notBitChord }
        guard file.version <= schemaVersion else { throw Failure.newerVersion }
        var restored = 0
        for (key, pref) in file.settings where prefixes.contains(where: key.hasPrefix) {
            if let value = pref.decoded {
                defaults.set(value, forKey: key)
                restored += 1
            }
        }
        stats.importAll(file.listening)
        return (file.listening.count, restored)
    }
}
