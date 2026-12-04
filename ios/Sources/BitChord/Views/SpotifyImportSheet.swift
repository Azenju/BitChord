import SwiftUI

/// "Importer une playlist Spotify" (SpotifyImportAlert): a public playlist's
/// link, its tracks looked up on YouTube Music, then a playlist made of them
/// on the account, or kept on this phone without one.
struct SpotifyImportSheet: View {
    let signedIn: Bool
    /// The YouTube Music playlist made (nil when kept on the phone), and its name.
    let onImported: (String?, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var language = ""
    @State private var privacy: PlaylistPrivacy = .private
    @State private var status: String?
    @State private var failed = false
    @State private var working = false
    @State private var unmatched: [SpotifyImportTrack]?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let missed = unmatched {
                        Text("\(missed.count) titres n'ont pas été trouvés sur YouTube Music")
                            .font(.system(size: 13))
                            .multilineTextAlignment(.center)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(missed.enumerated()), id: \.offset) { _, track in
                                    Text(track.artist.isEmpty ? track.title : "\(track.title) · \(track.artist)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.onSurfaceVariant)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                        .frame(maxHeight: 200)
                        .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        Text(status ?? (signedIn
                            ? "Collez un lien de playlist publique. Les titres sont recherchés sur YouTube Music."
                            : "Collez un lien de playlist publique. Les titres sont recherchés sur YouTube Music et enregistrés sur cet appareil."))
                            .font(.system(size: 13))
                            .foregroundStyle(failed ? Theme.accentRed : (status == nil ? Theme.onBackground : Theme.onSurfaceVariant))
                            .multilineTextAlignment(.center)
                        field("open.spotify.com/playlist/…", text: $link)
                            .keyboardType(.URL)
                        Text("Language preference")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        field("e.g. Punjabi, Marathi, Korean…", text: $language)
                        if signedIn {
                            Text("Qui peut la voir")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Picker("Qui peut la voir", selection: $privacy) {
                                ForEach(PlaylistPrivacy.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .disabled(working)
                        }
                        if working { ProgressView().padding(.top, 4) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .navigationTitle("Importer une playlist Spotify")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if unmatched != nil {
                    ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Annuler") { dismiss() }.disabled(working)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Importer") { start() }
                            .disabled(working || link.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(working)
        }
    }

    private func field(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .disabled(working)
    }

    private func start() {
        guard let id = SpotifyImport.playlistId(link) else {
            failed = true
            status = "Ce n'est pas un lien de playlist Spotify."
            return
        }
        failed = false
        working = true
        status = "Lecture de la playlist Spotify…"
        let preference = language
        let account = signedIn
        let chosenPrivacy = privacy
        Task { @MainActor in
            do {
                let playlist = try await SpotifyImport.fetch(id)
                status = "Recherche des titres 0 sur \(playlist.tracks.count)"
                let result = await SpotifyImport.match(playlist.tracks, language: preference, search: { query in
                    (try? await InnerTube.shared.searchSongs(query)) ?? []
                }, progress: { done, total in
                    await MainActor.run { status = "Recherche des titres \(done) sur \(total)" }
                })
                guard !result.songs.isEmpty else {
                    throw SpotifyImport.Failure(message: "Aucun de ces titres n'a été trouvé sur YouTube Music.")
                }
                var made: String?
                if account {
                    made = try? await InnerTube.shared.createPlaylist(title: playlist.title,
                                                                      videoIds: result.songs.map(\.videoId),
                                                                      privacy: chosenPrivacy.rawValue)
                }
                if made == nil {
                    LibraryStore.shared.savePlaylist(title: playlist.title, songs: result.songs)
                }
                Navigator.shared.show(made == nil && account
                    ? "Impossible de la créer sur YouTube Music ; « \(playlist.title) » a donc été enregistrée sur cet appareil."
                    : "« \(playlist.title) » importée")
                working = false
                onImported(made, playlist.title)
                if result.unmatched.isEmpty { dismiss() } else { unmatched = result.unmatched }
            } catch {
                working = false
                failed = true
                status = "Impossible d'importer la playlist : \(error.localizedDescription)"
            }
        }
    }
}
