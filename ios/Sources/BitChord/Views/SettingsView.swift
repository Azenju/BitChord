import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Compte") {
                    Label("Connexion YouTube Music : bientôt", systemImage: "person.crop.circle.badge.clock")
                        .foregroundStyle(.secondary)
                }
                Section("Bibliothèque") {
                    Button("Effacer l'historique d'écoute", role: .destructive) { library.clearHistory() }
                }
                Section("À propos") {
                    LabeledContent("Version", value: version)
                    Link("Code source (GPLv3)", destination: URL(string: "https://github.com/kushagrasinghx/BitChord")!)
                    Text("BitChord pour iOS est une réécriture SwiftUI de l'application Android BitChord. Paroles : LRCLIB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
            }
        }
    }
}
