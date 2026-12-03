import SwiftUI

/// "Sources Hi-Res": the addons tried before YouTube, as on Android.
struct AddonsView: View {
    @ObservedObject private var store = AddonStore.shared
    @State private var address = ""
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                TextField("https://exemple.com/manifest.json", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    HStack {
                        Text("Ajouter l'addon")
                        if adding { Spacer(); ProgressView() }
                    }
                }
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || adding)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Ajouter")
            } footer: {
                Text("Un addon est un serveur qui fournit des flux de meilleure qualité (FLAC, Hi-Res). BitChord n'en fournit aucun : colle l'adresse de celui que tu utilises. Chaque titre y est cherché avant YouTube, et YouTube reste la solution de secours.")
            }

            if !store.addons.isEmpty {
                Section {
                    ForEach(store.addons) { addon in
                        NavigationLink {
                            AddonDetailView(addon: addon)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(addon.name)
                                    Text(URL(string: addon.baseURL)?.host ?? addon.baseURL)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !addon.enabled {
                                    Text("Désactivé").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .onDelete { store.remove(at: $0) }
                    .onMove { store.move(from: $0, to: $1) }
                } header: {
                    Text("Tes addons")
                } footer: {
                    Text("Essayés dans cet ordre. Glisse pour supprimer.")
                }
            }
        }
        .navigationTitle("Sources Hi-Res")
        .toolbar { if !store.addons.isEmpty { EditButton() } }
    }

    private func add() {
        let text = address
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !adding else { return }
        adding = true
        error = nil
        Task {
            do {
                _ = try await store.add(address: text)
                address = ""
            } catch {
                self.error = "Impossible d'ajouter cet addon : \(error.localizedDescription)"
            }
            adding = false
        }
    }
}

private struct AddonDetailView: View {
    @ObservedObject private var store = AddonStore.shared
    @State private var addon: AddonConfig
    @State private var testQuery = ""
    @State private var testResult: String?
    @State private var testing = false

    init(addon: AddonConfig) {
        _addon = State(initialValue: addon)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Activé", isOn: $addon.enabled)
                LabeledContent("Adresse", value: addon.baseURL)
                if !addon.version.isEmpty { LabeledContent("Version", value: addon.version) }
            }
            if !addon.qualityOptions.isEmpty {
                Section("Qualité demandée") {
                    Picker("Qualité", selection: Binding(
                        get: { addon.quality ?? addon.qualityOptions.first?.value ?? "" },
                        set: { addon.quality = $0 }
                    )) {
                        ForEach(addon.qualityOptions, id: \.value) { Text($0.label).tag($0.value) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            Section {
                TextField("Titre et artiste", text: $testQuery)
                    .autocorrectionDisabled()
                Button {
                    test()
                } label: {
                    HStack {
                        Text("Tester une recherche")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(testQuery.isEmpty || testing)
                if let testResult {
                    Text(testResult).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } header: {
                Text("Test")
            }
        }
        .navigationTitle(addon.name)
        .onChange(of: addon) { _, value in store.update(value) }
    }

    private func test() {
        testing = true
        let config = addon, query = testQuery
        Task {
            do {
                let tracks = try await Addon.search(config, query: query)
                if let first = tracks.first {
                    var text = "\(tracks.count) résultat(s). 1er : \(first.title) — \(first.artist)"
                    if !first.audioQuality.isEmpty || !first.format.isEmpty {
                        text += " [\(first.audioQuality) \(first.format)]"
                    }
                    if first.streamURL == nil, !first.id.isEmpty {
                        let stream = try await Addon.stream(config, trackId: first.id)
                        text += stream.url.isEmpty
                            ? "\nFlux : aucun\(stream.error.map { " (\($0))" } ?? "")"
                            : "\nFlux : \(stream.label)\(stream.transport == "dash" ? " — DASH, illisible sur iOS" : "")"
                    }
                    testResult = text
                } else {
                    testResult = "Aucun résultat."
                }
            } catch {
                testResult = "Erreur : \(error.localizedDescription)"
            }
            testing = false
        }
    }
}
