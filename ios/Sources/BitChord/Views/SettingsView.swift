import SwiftUI
import UniformTypeIdentifiers

/// The settings' pages (SettingsCategory in SettingsSheet.kt), in Android's
/// order. Downloads are left out for now; the language is iOS's own setting.
enum SettingsCategory: String, CaseIterable, Identifiable, Hashable {
    case playback, content, appearance, performance, localMusic, storage, yourData, miscellaneous

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playback: return "Lecture"
        case .content: return "Préférences de contenu"
        case .appearance: return "Apparence"
        case .performance: return "Performance"
        case .localMusic: return "Musique locale"
        case .storage: return "Stockage"
        case .yourData: return "Sauvegarde et restauration"
        case .miscellaneous: return "Divers"
        }
    }

    var icon: String {
        switch self {
        case .playback: return "play.circle"
        case .content: return "play.rectangle"
        case .appearance: return "paintbrush"
        case .performance: return "speedometer"
        case .localMusic: return "music.note.house"
        case .storage: return "internaldrive"
        case .yourData: return "externaldrive.badge.timemachine"
        case .miscellaneous: return "ellipsis.circle"
        }
    }

    var rows: [SettingsRowID] {
        switch self {
        case .playback: return [.loudness, .loudnessSpeaker, .crossfade, .skipSilence, .spatialAudio, .equalizer]
        case .content: return [.recommendations, .preferMusicOnly, .hideRecents, .hideHomeVideos, .hideTopPicks, .hideHomeMoods, .squareVideos]
        case .appearance: return [.theme, .font, .systemTextSize, .reduceAnimation, .reduceDynamicBlur, .liquidGlass, .nativeTabBar, .zoomTransition, .glassPerformance,
                                  .progressiveBlur, .fullBleedArtwork, .fullBleedDetail, .showTotalDuration, .playerTheme,
                                  .animatedCover, .artistSignatures, .signatureURL, .hideLyricsPreview, .lyricsBlur,
                                  .lyricsSources, .translationLanguage]
        case .performance: return [.highPerformance, .refreshRate]
        case .localMusic: return [.localFolder, .allAudioFolders, .filterNonMusic]
        case .storage: return [.imageCache, .listeningHistory]
        case .yourData: return [.replay, .replayGenres, .exportData, .importData]
        case .miscellaneous: return [.playNextOnSwipe, .dontRepeat, .hideVolumeBar, .listenTogetherButton,
                                     .hideStatusBar, .queueHistory, .hideSongStatus, .bestPart, .nerdStats]
        }
    }
}

/// One row, with the words the search field finds it by (row(title, keywords…)).
enum SettingsRowID: String, Identifiable {
    case loudness, loudnessSpeaker, crossfade, skipSilence, spatialAudio, equalizer
    case recommendations, preferMusicOnly, hideRecents, hideHomeVideos, hideTopPicks, hideHomeMoods, squareVideos
    case theme, font, systemTextSize, reduceAnimation, reduceDynamicBlur, liquidGlass, nativeTabBar, zoomTransition, glassPerformance, progressiveBlur
    case fullBleedArtwork, fullBleedDetail, showTotalDuration, playerTheme, animatedCover, artistSignatures, signatureURL
    case hideLyricsPreview, lyricsBlur, lyricsSources, translationLanguage
    case highPerformance, refreshRate
    case localFolder, allAudioFolders, filterNonMusic
    case imageCache, listeningHistory
    case replay, replayGenres, exportData, importData
    case playNextOnSwipe, dontRepeat, hideVolumeBar, listenTogetherButton, hideStatusBar, queueHistory, hideSongStatus
    case bestPart, nerdStats

    var id: String { rawValue }

    var keywords: [String] {
        switch self {
        case .loudness: return ["Normalisation du volume", "loudness", "volume", "normaliser", "replaygain", "lufs"]
        case .loudnessSpeaker: return ["Désactiver sur le haut-parleur du téléphone", "loudness", "haut-parleur", "speaker"]
        case .crossfade: return ["Fondu enchaîné", "fondu", "crossfade", "transition", "gapless", "enchaîner"]
        case .skipSilence: return ["Ignorer les silences", "silence", "blanc", "pause"]
        case .spatialAudio: return ["Audio spatial", "spatial", "airpods", "dolby", "stéréo", "immersif"]
        case .equalizer: return ["Égaliseur", "eq", "basses", "aigus", "balance", "préréglage"]
        case .recommendations: return ["Recommandations personnalisées", "recommandations", "algorithme", "découverte",
                                       "familier", "profil", "radio", "pas intéressé", "bloquer", "artiste", "pourquoi"]
        case .preferMusicOnly: return ["Version musicale seule", "vidéo", "audio", "clip", "convertir", "titre"]
        case .hideRecents: return ["Masquer Récents", "récents", "historique", "accueil", "home"]
        case .hideHomeVideos: return ["Masquer les vidéos de l'accueil", "vidéo", "clip", "accueil", "home"]
        case .hideTopPicks: return ["Masquer Top Picks pour vous", "top picks", "recommandations", "accueil"]
        case .hideHomeMoods: return ["Masquer Trouvez votre humeur", "humeur", "mood", "accueil"]
        case .squareVideos: return ["Miniatures vidéo carrées", "vidéo", "miniature", "pochette", "lecteur"]
        case .theme: return ["Thème", "mode sombre", "mode clair", "dark", "light"]
        case .font: return ["Police", "typographie", "sf pro", "classique"]
        case .systemTextSize: return ["Taille du texte d'iOS", "taille", "texte", "dynamic type", "accessibilité", "gros caractères"]
        case .reduceAnimation: return ["Réduire les animations", "mouvement", "animation"]
        case .reduceDynamicBlur: return ["Réduire le flou dynamique", "flou", "performance", "verre"]
        case .liquidGlass: return ["Verre liquide", "verre", "flou", "liquid glass"]
        case .nativeTabBar: return ["Barre d'onglets d'iOS", "barre", "onglets", "tab bar", "native", "loupe"]
        case .zoomTransition: return ["Ouverture en zoom", "zoom", "transition", "animation", "album"]
        case .glassPerformance: return ["Meilleures performances du verre", "verre", "performance", "lag"]
        case .progressiveBlur: return ["Flou progressif", "flou", "barre d'état", "haut"]
        case .fullBleedArtwork: return ["Pochette plein écran", "pochette", "lecteur"]
        case .fullBleedDetail: return ["Pochette d'album/playlist plein écran", "pochette", "album", "playlist"]
        case .playerTheme: return ["Thème du lecteur", "fond", "lecteur", "dégradé", "classique", "simple", "flou"]
        case .artistSignatures: return ["Signatures d'artistes", "signature", "artiste", "logo"]
        case .signatureURL: return ["URL de l'API de signatures", "signature", "api", "url"]
        case .lyricsBlur: return ["Flouter les paroles non actives", "paroles", "flou"]
        case .translationLanguage: return ["Langue de traduction", "paroles", "traduire", "traduction"]
        case .showTotalDuration: return ["Afficher la durée totale", "barre", "temps restant", "durée"]
        case .animatedCover: return ["Pochette animée", "canvas", "vidéo", "données mobiles", "cellulaire"]
        case .hideLyricsPreview: return ["Masquer les paroles", "paroles", "aperçu", "lyrics"]
        case .lyricsSources: return ["Sources des paroles", "paroles", "lrclib", "traduction", "lyrics"]
        case .highPerformance: return ["Mode haute performance", "fréquence d'images", "taux de rafraîchissement", "hz", "batterie", "fluide", "promotion"]
        case .refreshRate: return ["Taux de rafraîchissement", "hz", "fréquence d'images"]
        case .localFolder: return ["Dossier de musique locale", "dossier", "hors ligne", "fichiers", "local"]
        case .allAudioFolders: return ["Utiliser tous les dossiers audio", "dossier", "local"]
        case .filterNonMusic: return ["Filtrer l'audio non musical", "podcast", "enregistrement", "mémo vocal"]
        case .imageCache: return ["Vider le cache des images", "cache", "pochette", "espace"]
        case .listeningHistory: return ["Effacer l'historique d'écoute", "historique", "écoute"]
        case .replay: return ["Replay", "statistiques", "historique", "wrapped", "récap"]
        case .replayGenres: return ["Déterminer les genres", "genre", "replay", "last.fm"]
        case .exportData: return ["Exporter les données", "sauvegarde", "backup"]
        case .importData: return ["Importer des données", "sauvegarde", "restaurer", "backup"]
        case .playNextOnSwipe: return ["Lire ensuite en glissant", "glisser", "file", "swipe"]
        case .dontRepeat: return ["Ne pas répéter les chansons dans la session actuelle", "radio", "suggestions"]
        case .hideVolumeBar: return ["Masquer la barre de volume", "volume", "lecteur"]
        case .listenTogetherButton: return ["Afficher le bouton Écouter ensemble", "party", "jam", "sortie", "écouteurs", "lecteur"]
        case .hideStatusBar: return ["Masquer la barre d'état dans le lecteur", "barre d'état", "plein écran", "immersif", "lecteur"]
        case .bestPart: return ["Bouton Meilleur passage", "meilleur passage", "refrain", "sauter", "réécouté"]
        case .queueHistory: return ["Afficher l'historique de la file", "lecteur", "file", "historique"]
        case .hideSongStatus: return ["Masquer le statut du titre", "lecteur", "lecture depuis"]
        case .nerdStats: return ["Afficher les statistiques techniques", "debug", "débit", "codec"]
        }
    }

    func matches(_ query: String) -> Bool {
        let words = query.split(separator: " ")
        return words.allSatisfy { word in
            keywords.contains { $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var addons = AddonStore.shared
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    @EnvironmentObject private var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @AppStorage(AppPrefs.wifiQuality) private var wifiQuality = AudioQuality.medium.rawValue
    @AppStorage(AppPrefs.cellularQuality) private var cellularQuality = AudioQuality.medium.rawValue
    @ObservedObject private var party = ListenTogether.shared
    /// Pushed inside another navigation stack rather than shown as a sheet.
    var embedded = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack {
                content
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
                    }
            }
        }
    }

    private var content: some View {
        List {
            if searching {
                searchResults
            } else {
                Section {
                    NavigationLink {
                        AccountSettingsView()
                    } label: {
                        accountRow
                    }
                    NavigationLink {
                        ListenTogetherView()
                    } label: {
                        SettingsLabel(icon: "person.3", title: "Écouter ensemble",
                                      subtitle: party.code.map { "Dans une session · \($0)" }
                                          ?? "Partagez un code et écoutez la même musique, en même temps",
                                      value: party.inParty && party.members.count > 1 ? "\(party.members.count)" : nil)
                    }
                }
                Section("Qualité audio") {
                    NavigationLink {
                        AddonsView()
                    } label: {
                        SettingsLabel(icon: "puzzlepiece.extension", title: "Sources",
                                      subtitle: "D'où vient l'audio et l'ordre utilisé",
                                      value: addons.active.isEmpty ? nil : "\(addons.active.count)")
                    }
                    qualityRow(title: "En Wi-Fi", icon: "wifi", selection: $wifiQuality, inUse: !canvasSettings.metered)
                    qualityRow(title: "En données mobiles", icon: "antenna.radiowaves.left.and.right",
                               selection: $cellularQuality, inUse: canvasSettings.metered)
                }
                Section {
                    ForEach(SettingsCategory.allCases) { category in
                        NavigationLink {
                            SettingsCategoryPage(category: category)
                        } label: {
                            SettingsLabel(icon: category.icon, title: category.title)
                        }
                    }
                }
                Section("À propos") {
                    LabeledContent("Version", value: version)
                    Link("Code source (GPLv3)", destination: URL(string: "https://github.com/kushagrasinghx/BitChord")!)
                    Text("BitChord pour iOS est une réécriture SwiftUI de l'application Android BitChord. Paroles : lrc.red, BiniLyrics, BetterLyrics, LyricsPlus, Unison, YouTube Music, KuGou et LRCLIB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Rechercher dans les paramètres")
        .navigationTitle("Paramètres")
        .navigationBarTitleDisplayMode(.large)
    }

    /// With a query, the matching rows answer here, under their pages' names.
    @ViewBuilder private var searchResults: some View {
        let hits = SettingsCategory.allCases.filter { category in
            category.rows.contains { $0.matches(query) }
        }
        if hits.isEmpty {
            Text("Aucun paramètre ne correspond à « \(query) »")
                .foregroundStyle(.secondary)
        } else {
            ForEach(hits) { category in
                Section(category.title) {
                    ForEach(category.rows.filter { $0.matches(query) }) { SettingsRowView(row: $0) }
                }
            }
        }
    }

    private var accountRow: some View {
        HStack(spacing: 12) {
            AccountBadge(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Compte et intégrations")
                Text(account.session?.handle ?? (account.isSignedIn ? "Connecté" : "Non connecté"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func qualityRow(title: String, icon: String, selection: Binding<String>, inUse: Bool) -> some View {
        NavigationLink {
            QualityChoicePage(title: title, selection: selection)
        } label: {
            SettingsLabel(icon: icon, title: title, badge: inUse ? "Utilisé" : nil,
                          value: (AudioQuality(rawValue: selection.wrappedValue) ?? .medium).label)
        }
    }
}

/// A row's glyph, title, grey line under it, and its value at the trailing edge (SettingsRow).
struct SettingsLabel: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var value: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.primary)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.primary.opacity(0.18), in: Capsule())
                            .foregroundStyle(Theme.primary)
                    }
                }
                if let subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let value {
                Text(value).foregroundStyle(.secondary)
            }
        }
    }
}

/// A toggle drawn as a SettingsRow with its switch.
struct SettingsToggle: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsLabel(icon: icon, title: title, subtitle: subtitle)
        }
    }
}

/// One category as a page of its own.
struct SettingsCategoryPage: View {
    let category: SettingsCategory

    var body: some View {
        List {
            Section {
                ForEach(category.rows) { SettingsRowView(row: $0) }
            }
        }
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.large)
    }
}

/// Every row's control, wherever it is drawn: on its page or in search results.
struct SettingsRowView: View {
    let row: SettingsRowID

    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerModel
    @ObservedObject private var canvasSettings = CanvasSettings.shared
    @ObservedObject private var lyrics = LyricsSettings.shared
    @AppStorage(AppPrefs.loudnessNormalization) private var loudness = true
    @AppStorage(AppPrefs.loudnessOffOnSpeaker) private var loudnessOffOnSpeaker = true
    @AppStorage(AppPrefs.preferMusicOnlyKey) private var preferMusicOnly = false
    @AppStorage(AppPrefs.hideRecents) private var hideRecents = false
    @AppStorage(AppPrefs.hideHomeVideos) private var hideHomeVideos = false
    @AppStorage(AppPrefs.hideTopPicks) private var hideTopPicks = false
    @AppStorage(AppPrefs.hideHomeMoods) private var hideHomeMoods = false
    @AppStorage(AppPrefs.squareVideoThumbnails) private var squareVideos = false
    @AppStorage(AppPrefs.showTotalDuration) private var showTotalDuration = false
    @AppStorage(AppPrefs.theme) private var theme = "dark"
    @AppStorage(AppPrefs.font) private var font = "default"
    @AppStorage(AppPrefs.reduceAnimation) private var reduceAnimation = false
    @AppStorage(AppPrefs.reduceDynamicBlur) private var reduceDynamicBlur = false
    @AppStorage(AppPrefs.liquidGlass) private var liquidGlass = true
    @AppStorage(AppPrefs.nativeTabBar) private var nativeTabBar = true
    @AppStorage(AppPrefs.zoomTransition) private var zoomTransition = true
    @AppStorage(AppPrefs.systemTextSize) private var systemTextSize = true
    @AppStorage(TasteSettings.enabledKey) private var recsEnabled = false
    @AppStorage(AppPrefs.glassPerformance) private var glassPerformance = false
    @AppStorage(AppPrefs.progressiveBlur) private var progressiveBlur = false
    @AppStorage(AppPrefs.fullBleedArtwork) private var fullBleedArtwork = true
    @AppStorage(AppPrefs.fullBleedDetailArtwork) private var fullBleedDetail = false
    @AppStorage(AppPrefs.playerTheme) private var playerTheme = "default"
    @AppStorage(AppPrefs.signaturesEnabled) private var signaturesOn = false
    @AppStorage(AppPrefs.signaturesURL) private var signaturesBase = ""
    @AppStorage(AppPrefs.hideVolumeBar) private var hideVolumeBar = false
    @AppStorage(AppPrefs.showListenTogetherButton) private var listenTogetherButton = false
    @AppStorage(AppPrefs.hideSongStatus) private var hideSongStatus = false
    @AppStorage(AppPrefs.hideStatusBarInPlayer) private var hideStatusBar = false
    @AppStorage(AppPrefs.showBestPart) private var showBestPart = true
    @AppStorage(AppPrefs.showNerdStats) private var showNerdStats = false
    @AppStorage(QueuePrefs.showHistoryKey) private var showQueueHistory = false
    @AppStorage(QueuePrefs.swipeToPlayNextKey) private var swipeToPlayNext = false
    @State private var cacheBytes = URLCache.shared.currentDiskUsage
    @AppStorage(AudioEffects.skipSilenceKey) private var skipSilence = false
    @AppStorage(AppPrefs.crossfade) private var crossfade = 0
    @AppStorage(AudioEffects.spatialKey) private var spatialAudio = false
    @ObservedObject private var effects = AudioEffects.shared
    @State private var historyCleared = false
    @AppStorage(ArtistFacts.genresKey) private var replayGenres = false
    @AppStorage(ScrobblePrefs.lastfmApiKey) private var lastfmKey = ""
    @AppStorage(PerformanceMode.enabledKey) private var highPerformance = false
    @AppStorage(PerformanceMode.rateKey) private var refreshRate = 0
    @State private var performanceWarning = false
    @ObservedObject private var localMusic = LocalMusic.shared
    @State private var pickingFolder = false
    @State private var importing = false
    @State private var dataStatus: String?
    @State private var exportURL: URL?

    var body: some View {
        switch row {
        case .recommendations:
            NavigationLink {
                RecommendationsPage()
            } label: {
                SettingsLabel(icon: "wand.and.stars", title: "Recommandations personnalisées",
                              subtitle: "La radio apprend de vos écoutes",
                              value: recsEnabled ? "Activées" : "Désactivées")
            }
        case .loudness:
            SettingsToggle(icon: "speaker.wave.2", title: "Normalisation du volume",
                           subtitle: "Ramène chaque titre à la même intensité sonore", isOn: $loudness)
                .onChange(of: loudness) { player.applyLoudness() }
        case .loudnessSpeaker:
            if loudness {
                Toggle("Désactiver sur le haut-parleur du téléphone", isOn: $loudnessOffOnSpeaker)
                    .padding(.leading, 40)
                    .onChange(of: loudnessOffOnSpeaker) { player.applyLoudness() }
            }
        case .preferMusicOnly:
            SettingsToggle(icon: "music.note", title: "Version musicale seule",
                           subtitle: "Les clips sont lus dans leur version audio, et le titre suivant de la file est converti à l'avance",
                           isOn: $preferMusicOnly)
                .onChange(of: preferMusicOnly) { player.musicOnlyChanged() }
        case .hideRecents:
            SettingsToggle(icon: "eye.slash", title: "Masquer Récents", isOn: $hideRecents)
        case .hideHomeVideos:
            SettingsToggle(icon: "eye.slash", title: "Masquer les vidéos de l'accueil",
                           subtitle: "Les étagères faites seulement de vidéos disparaissent aussi. La recherche, les artistes et les playlists les montrent toujours",
                           isOn: $hideHomeVideos)
        case .hideTopPicks:
            SettingsToggle(icon: "sparkles", title: "Masquer Top Picks pour vous", isOn: $hideTopPicks)
        case .hideHomeMoods:
            SettingsToggle(icon: "star", title: "Masquer Trouvez votre humeur", isOn: $hideHomeMoods)
        case .squareVideos:
            SettingsToggle(icon: "square.grid.2x2", title: "Miniatures vidéo carrées",
                           subtitle: "Affiche les clips en carré partout, lecteur compris", isOn: $squareVideos)
        case .theme:
            VStack(alignment: .leading, spacing: 12) {
                SettingsLabel(icon: "circle.lefthalf.filled", title: "Thème")
                Picker("Thème", selection: $theme) {
                    Text("Système").tag("system")
                    Text("Clair").tag("light")
                    Text("Sombre").tag("dark")
                }
                .pickerStyle(.segmented)
                .padding(.leading, 40)
            }
            .padding(.vertical, 4)
        case .font:
            NavigationLink {
                FontChoicePage(selection: $font)
            } label: {
                SettingsLabel(icon: "textformat", title: "Police",
                              subtitle: AppFontChoice(rawValue: font)?.detail ?? AppFontChoice.standard.detail,
                              value: (AppFontChoice(rawValue: font) ?? .standard).label)
            }
        case .reduceAnimation:
            SettingsToggle(icon: "figure.walk.motion", title: "Réduire les animations",
                           subtitle: "Fige le dégradé du lecteur principal au lieu de le faire dériver",
                           isOn: $reduceAnimation)
        case .reduceDynamicBlur:
            SettingsToggle(icon: "drop.triangle", title: "Réduire le flou dynamique",
                           subtitle: "Remplace le verre dépoli par des couleurs unies dans toute l'application",
                           isOn: $reduceDynamicBlur)
        case .liquidGlass:
            if #available(iOS 26.0, *) {
                SettingsToggle(icon: "sparkles", title: "Verre liquide",
                               subtitle: "Le verre réfracté d'iOS 26 sur la barre flottante et les boutons du lecteur",
                               isOn: $liquidGlass)
            } else {
                SettingsLabel(icon: "sparkles", title: "Verre liquide", subtitle: "Nécessite iOS 26")
                    .opacity(0.5)
            }
        case .nativeTabBar:
            if #available(iOS 26.0, *) {
                SettingsToggle(icon: "dock.rectangle", title: "Barre d'onglets d'iOS",
                               subtitle: "La barre système d'iOS 26, avec sa loupe et le titre en cours au-dessus. Désactivée, la barre flottante de BitChord la remplace",
                               isOn: $nativeTabBar)
            }
        case .systemTextSize:
            SettingsToggle(icon: "textformat.size", title: "Taille du texte d'iOS",
                           subtitle: "Le texte suit la taille choisie dans Réglages › Luminosité et affichage › Taille du texte. Désactivée, l'app garde ses tailles d'origine",
                           isOn: $systemTextSize)
        case .zoomTransition:
            if #available(iOS 18.0, *) {
                SettingsToggle(icon: "arrow.up.left.and.arrow.down.right", title: "Ouverture en zoom",
                               subtitle: "Un album, une playlist ou une catégorie s'ouvre en grandissant depuis sa pochette",
                               isOn: $zoomTransition)
            }
        case .glassPerformance:
            // Each qualifies the glass, so only while it is on.
            if #available(iOS 26.0, *) {
                if liquidGlass && !reduceDynamicBlur {
                    Toggle("Meilleures performances du verre", isOn: $glassPerformance)
                        .padding(.leading, 40)
                }
            }
        case .progressiveBlur:
            if #available(iOS 26.0, *) {
                if liquidGlass && !reduceDynamicBlur {
                    Toggle("Flou progressif", isOn: $progressiveBlur)
                        .padding(.leading, 40)
                }
            }
        case .fullBleedArtwork:
            SettingsToggle(icon: "arrow.up.left.and.arrow.down.right", title: "Pochette plein écran",
                           subtitle: "Étend la pochette jusqu'aux bords du lecteur au lieu d'un carré",
                           isOn: $fullBleedArtwork)
        case .fullBleedDetail:
            SettingsToggle(icon: "arrow.up.left.and.arrow.down.right", title: "Pochette d'album/playlist plein écran",
                           subtitle: "Étend les pochettes d'albums et de playlists jusqu'aux bords de la page au lieu d'un cadre",
                           isOn: $fullBleedDetail)
        case .playerTheme:
            VStack(alignment: .leading, spacing: 12) {
                SettingsLabel(icon: "circle.hexagongrid", title: "Thème du lecteur",
                              subtitle: PlayerThemeChoice(rawValue: playerTheme)?.detail ?? PlayerThemeChoice.standard.detail)
                Picker("Thème du lecteur", selection: $playerTheme) {
                    ForEach(PlayerThemeChoice.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .padding(.leading, 40)
            }
            .padding(.vertical, 4)
        case .artistSignatures:
            SettingsToggle(icon: "signature", title: "Signatures d'artistes",
                           subtitle: "Affiche une signature manuscrite quand Apple Music n'a pas de logo de titre",
                           isOn: Binding(get: { signaturesOn }, set: { signaturesOn = $0; ArtistSignatures.clear() }))
        case .signatureURL:
            if signaturesOn {
                NavigationLink {
                    SignatureAPIPage(base: $signaturesBase)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("URL de l'API de signatures")
                        Text(ArtistSignatures.isValidBase(signaturesBase) ? ArtistSignatures.normalizeBase(signaturesBase)
                             : "Non configuré — touchez pour définir l'URL de l'API")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 40)
            }
        case .lyricsBlur:
            SettingsToggle(icon: "camera.filters", title: "Flouter les paroles non actives",
                           subtitle: "Garde l'attention sur la ligne actuelle", isOn: $lyrics.blurInactive)
        case .translationLanguage:
            Picker(selection: $lyrics.translationLanguage) {
                ForEach(LyricsSettings.languages, id: \.code) { language in
                    Text(language.name).tag(language.code)
                }
            } label: {
                SettingsLabel(icon: "character.bubble", title: "Langue de traduction")
            }
            .pickerStyle(.navigationLink)
        case .showTotalDuration:
            SettingsToggle(icon: "timer", title: "Afficher la durée totale",
                           subtitle: "Affiche la durée complète du titre au lieu du temps restant",
                           isOn: $showTotalDuration)
        case .animatedCover:
            SettingsToggle(icon: "play.square.stack", title: "Pochette animée",
                           subtitle: "Lit la vidéo en boucle que proposent certaines sorties au lieu d'une pochette fixe",
                           isOn: $canvasSettings.animatedCanvas)
            // Part of the switch above, and only while it is on.
            if canvasSettings.animatedCanvas {
                Toggle("Lire la pochette animée avec les données mobiles", isOn: $canvasSettings.canvasOverCellular)
                    .padding(.leading, 40)
            }
        case .hideLyricsPreview:
            SettingsToggle(icon: "quote.bubble", title: "Masquer les paroles",
                           subtitle: "Masque la ligne de paroles dans le lecteur",
                           isOn: Binding(get: { !lyrics.showPreview }, set: { lyrics.showPreview = !$0 }))
        case .lyricsSources:
            NavigationLink {
                LyricsSettingsView()
            } label: {
                SettingsLabel(icon: "text.quote", title: "Sources des paroles")
            }
        case .crossfade:
            // Android's SliderRow: 0 to 12 s by the second, "Désactivé" at 0.
            VStack(alignment: .leading, spacing: 8) {
                SettingsLabel(icon: "water.waves", title: "Fondu enchaîné",
                              subtitle: "Fait fondre une piste dans la suivante",
                              value: crossfade == 0 ? "Désactivé" : "\(crossfade) s")
                Slider(value: Binding(get: { Double(crossfade) }, set: { crossfade = Int($0.rounded()) }),
                       in: 0...12, step: 1)
                    .padding(.leading, 40)
            }
        case .skipSilence:
            SettingsToggle(icon: "forward.end", title: "Ignorer les silences",
                           subtitle: "Coupe les silences de plus d'une seconde",
                           isOn: Binding(get: { skipSilence }, set: { skipSilence = $0; AudioEffects.shared.setSkipSilence($0) }))
        case .spatialAudio:
            SettingsToggle(icon: "airpods", title: "Audio spatial",
                           subtitle: "Élargit les pistes stéréo pour une expérience plus immersive (à partir du titre suivant)",
                           isOn: $spatialAudio)
        case .equalizer:
            NavigationLink {
                EqualizerView()
            } label: {
                SettingsLabel(icon: "slider.vertical.3", title: "Égaliseur",
                              subtitle: "Façonne le son dans BitChord",
                              value: effects.settings.enabled ? "Activé" : nil)
            }
        case .highPerformance:
            SettingsToggle(icon: "gauge.with.dots.needle.67percent", title: "Mode haute performance",
                           subtitle: highPerformance
                               ? "\(PerformanceMode.shared.rate) Hz demandés. iOS peut le réduire si nécessaire."
                               : "Utilise toutes les animations et le flou, et demande un taux de rafraîchissement plus élevé",
                           isOn: Binding(get: { highPerformance }, set: { on in
                               if on {
                                   performanceWarning = true
                               } else {
                                   highPerformance = false
                                   PerformanceMode.shared.apply()
                               }
                           }))
                .alert("Avant d'activer", isPresented: $performanceWarning) {
                    Button("Annuler", role: .cancel) {}
                    Button("Activer") {
                        highPerformance = true
                        PerformanceMode.shared.apply()
                    }
                } message: {
                    Text("Des taux de rafraîchissement plus élevés consomment plus de batterie, de CPU et de GPU, et peuvent faire chauffer votre appareil.")
                }
        case .refreshRate:
            if highPerformance && PerformanceMode.supportedRates.count > 1 {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsLabel(icon: "film.stack", title: "Taux de rafraîchissement")
                    Picker("Taux de rafraîchissement", selection: Binding(
                        get: { PerformanceMode.shared.rate },
                        set: { refreshRate = $0; PerformanceMode.shared.apply() }
                    )) {
                        ForEach(PerformanceMode.supportedRates, id: \.self) { Text("\($0) Hz").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.leading, 40)
                }
                .padding(.vertical, 4)
            }
        case .localFolder:
            Button { pickingFolder = true } label: {
                SettingsLabel(icon: "folder", title: "Dossier de musique locale",
                              subtitle: localMusic.folderName ?? "Tous les dossiers audio")
            }
            .foregroundStyle(.primary)
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { localMusic.choose(url) }
            }
        case .allAudioFolders:
            if localMusic.folderName != nil {
                Button { localMusic.useDefaultFolder() } label: {
                    SettingsLabel(icon: "music.note.list", title: "Utiliser tous les dossiers audio",
                                  subtitle: "Supprime la limite de dossier et analyse la musique de BitChord dans Fichiers")
                }
                .foregroundStyle(.primary)
            }
        case .filterNonMusic:
            SettingsToggle(icon: "line.3.horizontal.decrease.circle", title: "Filtrer l'audio non musical",
                           subtitle: "Masque les extraits de moins de 30 secondes, les fichiers WAV, les notes vocales, les enregistrements et les sons système",
                           isOn: Binding(get: { localMusic.filterNonMusic }, set: { localMusic.filterNonMusic = $0 }))
        case .imageCache:
            Button {
                URLCache.shared.removeAllCachedResponses()
                cacheBytes = URLCache.shared.currentDiskUsage
            } label: {
                SettingsLabel(icon: "photo.stack", title: "Vider le cache des images",
                              value: ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
            }
            .foregroundStyle(.primary)
        case .listeningHistory:
            Button(role: .destructive) {
                library.clearHistory()
                historyCleared = true
            } label: {
                SettingsLabel(icon: "clock.arrow.circlepath", title: "Effacer l'historique d'écoute",
                              value: historyCleared ? "Effacé" : nil)
            }
        case .replay:
            NavigationLink {
                ReplayView()
            } label: {
                SettingsLabel(icon: "chart.bar.xaxis", title: "Replay",
                              subtitle: "Vos meilleures chansons, artistes, albums et genres")
            }
        case .replayGenres:
            SettingsToggle(icon: "guitars", title: "Déterminer les genres",
                           subtitle: lastfmKey.trimmingCharacters(in: .whitespaces).isEmpty
                               ? "Nécessite une clé API Last.fm, à saisir dans Compte et intégrations › Last.fm"
                               : replayGenres
                               ? "Demande à Last.fm les genres d'un artiste. Seul le nom de l'artiste est envoyé."
                               : "Le graphique des genres de Replay reste masqué tant que cette option est désactivée",
                           isOn: $replayGenres)
        case .exportData:
            Group {
                if let exportURL {
                    ShareLink(item: exportURL) {
                        SettingsLabel(icon: "square.and.arrow.up", title: "Exporter les données",
                                      subtitle: "Paramètres et historique d'écoute, en un fichier JSON")
                    }
                } else {
                    SettingsLabel(icon: "square.and.arrow.up", title: "Exporter les données",
                                  subtitle: "Paramètres et historique d'écoute, en un fichier JSON")
                }
            }
            .foregroundStyle(.primary)
            .task { exportURL = await Self.writeExport() }
        case .importData:
            Button { importing = true } label: {
                SettingsLabel(icon: "square.and.arrow.down", title: "Importer des données",
                              subtitle: dataStatus ?? "Remplace les paramètres et l'historique sur cet appareil")
            }
            .foregroundStyle(.primary)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let restored = try Backup.restore(data)
                    dataStatus = "Importé : \(restored.settings) réglages, \(restored.months) mois d'écoute"
                    LyricsSettings.shared.reload()
                    CanvasSettings.shared.reload()
                    AudioEffects.shared.reload()
                } catch {
                    dataStatus = "Import impossible : \(error.localizedDescription)"
                }
            }
        case .playNextOnSwipe:
            SettingsToggle(icon: "text.line.first.and.arrowtriangle.forward", title: "Lire ensuite en glissant",
                           subtitle: swipeToPlayNext ? "Glisser une chanson la fait jouer ensuite"
                               : "Lorsque c'est désactivé, glisser ajoute la chanson à la fin de la file d'attente",
                           isOn: $swipeToPlayNext)
        case .dontRepeat:
            SettingsToggle(icon: "repeat", title: "Ne pas répéter les chansons dans la session actuelle",
                           subtitle: "La lecture automatique ne proposera pas une chanson déjà jouée ou suggérée pendant cette session",
                           isOn: $player.dontRepeatSuggestions)
        case .hideVolumeBar:
            SettingsToggle(icon: "speaker.slash", title: "Masquer la barre de volume",
                           subtitle: "Retire le curseur de volume du lecteur principal", isOn: $hideVolumeBar)
        case .listenTogetherButton:
            SettingsToggle(icon: "person.3", title: "Afficher le bouton Écouter ensemble",
                           subtitle: "Si désactivé, le lecteur n'affiche que le bouton de sortie audio entre les paroles et la file d'attente",
                           isOn: $listenTogetherButton)
        case .hideStatusBar:
            SettingsToggle(icon: "menubar.rectangle", title: "Masquer la barre d'état dans le lecteur",
                           subtitle: "Masque l'heure, la batterie et les icônes de notification tant que le lecteur principal est ouvert",
                           isOn: $hideStatusBar)
        case .bestPart:
            SettingsToggle(icon: "music.note", title: "Bouton Meilleur passage",
                           subtitle: "Un bouton sur la pochette qui saute au passage le plus réécouté du titre",
                           isOn: $showBestPart)
        case .queueHistory:
            SettingsToggle(icon: "clock.arrow.circlepath", title: "Afficher l'historique de la file",
                           subtitle: "Affiche jusqu'à 25 titres déjà écoutés au-dessus de « En cours de lecture » dans la file",
                           isOn: $showQueueHistory)
        case .hideSongStatus:
            SettingsToggle(icon: "text.badge.minus", title: "Masquer le statut du titre",
                           subtitle: "Masque le texte « Lecture depuis » ou « Lu par » dans le lecteur principal",
                           isOn: $hideSongStatus)
        case .nerdStats:
            SettingsToggle(icon: "chart.bar.doc.horizontal", title: "Afficher les statistiques techniques",
                           subtitle: "Codec, débit et fréquence d'échantillonnage sur le lecteur", isOn: $showNerdStats)
        }
    }
}

extension SettingsRowView {
    /// The backup, written where the share sheet can hand it on.
    static func writeExport() async -> URL? {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let data = await Task.detached { Backup.export(versionName: version) }.value
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("BitChord-sauvegarde-\(formatter.string(from: Date())).json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// "Police" (SettingsChoiceKind.FONT): the two cuts, the one in force ticked.
enum AppFontChoice: String, CaseIterable, Identifiable {
    case standard = "default", legacy

    var id: String { rawValue }
    var label: String { self == .standard ? "Par défaut" : "Classique" }
    var detail: String {
        self == .standard ? "SF Pro Display · Graisses d'Apple Music" : "SF Pro Display · Graisses épaisses d'origine"
    }
}

/// "Thème du lecteur" (PlayerTheme).
enum PlayerThemeChoice: String, CaseIterable, Identifiable {
    case standard = "default", simple, legacy

    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "Par défaut"
        case .simple: return "Simple"
        case .legacy: return "Classique"
        }
    }
    var detail: String {
        switch self {
        case .standard: return "Les couleurs de la pochette se prolongent en dessous"
        case .simple: return "La pochette floutée derrière tout le lecteur"
        case .legacy: return "Restaure les formes colorées animées de la v1.5"
        }
    }
}

struct FontChoicePage: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach(AppFontChoice.allCases) { choice in
                    Button {
                        selection = choice.rawValue
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(choice.label)
                                    .font(.system(size: 17, weight: choice == .legacy ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                Text(choice.detail).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selection == choice.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(Theme.primary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Classique rétablit la typographie plus épaisse et plus serrée que l'app utilisait avant de s'aligner sur Apple Music. Elle s'applique en quittant les paramètres.")
            }
        }
        .navigationTitle("Police")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "URL de l'API de signatures" (SignatureApiEditor): the base, tested
/// against its health check before it is kept.
struct SignatureAPIPage: View {
    @Binding var base: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var testing = false
    @State private var status: String?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                TextField("https://signatures.example.com", text: $draft)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(testing)
            } footer: {
                Text(status ?? "Affiche une signature manuscrite quand Apple Music n'a pas de logo de titre")
                    .foregroundStyle(failed ? Theme.accentRed : .secondary)
            }
            Section {
                Button {
                    save()
                } label: {
                    HStack {
                        Text("Enregistrer")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(testing || !ArtistSignatures.isValidBase(draft))
                if !base.isEmpty {
                    Button("Supprimer", role: .destructive) {
                        base = ""
                        ArtistSignatures.clear()
                        dismiss()
                    }
                    .disabled(testing)
                }
            }
        }
        .navigationTitle("URL de l'API de signatures")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { draft = base }
    }

    private func save() {
        let normalized = ArtistSignatures.normalizeBase(draft)
        testing = true
        failed = false
        status = nil
        Task { @MainActor in
            let ok = await ArtistSignatures.checkHealth(normalized)
            testing = false
            if ok {
                base = normalized
                ArtistSignatures.clear()
                Navigator.shared.show("Connecté")
                dismiss()
            } else {
                failed = true
                status = "Impossible de joindre l'API à cette URL"
            }
        }
    }
}

/// A quality ceiling's options in a card, the one in force ticked (SettingsChoicePage).
struct QualityChoicePage: View {
    let title: String
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach(AudioQuality.allCases) { quality in
                    Button {
                        selection = quality.rawValue
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(quality.label).foregroundStyle(.primary)
                                Text("\(quality.detail) · \(quality.hourly)")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selection == quality.rawValue {
                                Image(systemName: "checkmark").foregroundStyle(Theme.primary)
                            }
                        }
                    }
                }
            } footer: {
                Text("Sans Premium, YouTube plafonne à l'AAC 128 kbps. Pour du FLAC ou du Hi-Res, ajoute un addon dans Sources. Le changement vaut à partir du titre suivant.")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Compte et intégrations: the YouTube Music session.
struct AccountSettingsView: View {
    @EnvironmentObject private var account: AccountStore
    @State private var showLogin = false

    var body: some View {
        List {
            accountSection
            ScrobblingSections()
        }
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        .navigationTitle("Compte et intégrations")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var accountSection: some View {
            Section {
                if let session = account.session {
                    HStack(spacing: 12) {
                        AccountBadge(size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.name ?? "Compte YouTube Music").font(.headline)
                            if let handle = session.handle { Text(handle).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    Button("Se déconnecter", role: .destructive) { account.signOut() }
                } else {
                    Button {
                        showLogin = true
                    } label: {
                        Label("Se connecter à YouTube Music", systemImage: "person.crop.circle.badge.plus")
                    }
                }
            } header: {
                Text("YouTube Music")
            } footer: {
                if !account.isSignedIn {
                    Text("Ton accueil personnalisé, tes playlists, tes titres aimés et tes mixes. La session reste sur le téléphone, dans le trousseau.")
                }
            }
    }
}
