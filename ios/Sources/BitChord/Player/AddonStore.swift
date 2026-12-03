import Foundation

/// The addons the user added, in the order they are asked. Stored on the phone.
@MainActor
final class AddonStore: ObservableObject {
    static let shared = AddonStore()
    private static let key = "sources.addons"

    @Published private(set) var addons: [AddonConfig] = []

    var active: [AddonConfig] { addons.filter(\.enabled) }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([AddonConfig].self, from: data) {
            addons = saved
        }
    }

    /// Reads the manifest, checks the addon can be used here, and adds it.
    func add(address: String) async throws -> AddonConfig {
        let base = Addon.normalizeBase(address)
        guard URL(string: base)?.host != nil else { throw AddonError.badAddress }
        let manifest = try await Addon.manifest(base: base)
        guard manifest.isPlayable else { throw AddonError.notPlayable }
        guard !manifest.requiresBitChordAuth else { throw AddonError.needsBitChordAuth }
        let config = AddonConfig(
            baseURL: base,
            name: manifest.displayName.isEmpty ? (URL(string: base)?.host ?? base) : manifest.displayName,
            version: manifest.version,
            defaults: manifest.defaults,
            qualityOptions: manifest.qualityOptions
        )
        addons.removeAll { $0.baseURL == base }
        addons.append(config)
        save()
        return config
    }

    func update(_ config: AddonConfig) {
        guard let index = addons.firstIndex(where: { $0.id == config.id }) else { return }
        addons[index] = config
        save()
    }

    func remove(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) { addons.remove(at: index) }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().map { addons[$0] }
        var rest = addons.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(insertAt, 0), rest.count))
        addons = rest
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(addons) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
