import SwiftUI
import UIKit
import WidgetKit

// "En cours de lecture": the track BitChord is playing, on the home screen
// and the lock screen. The app writes it to the App Group (WidgetShare.swift);
// a tap opens the player (bitchord://nowplaying). No buttons: a widget's
// buttons run App Intents, whose metadata xtool does not build.

/// The same struct as the app's (Player/WidgetShare.swift): keep the two alike.
struct WidgetNowPlaying: Codable, Equatable {
    var videoId: String
    var title: String
    var artist: String
    var isPlaying: Bool
    var hasArtwork: Bool
}

enum SharedStore {
    static let stateFile = "widget-now-playing.json"
    static let artworkFile = "widget-artwork.jpg"

    /// The app's group: "group." + the app's bundle id, which is this
    /// extension's own less its last part (xtool names it app.BitChordWidget).
    static var container: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let app = id.split(separator: ".").dropLast().joined(separator: ".")
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group." + app)
    }

    static func read() -> (WidgetNowPlaying, UIImage?)? {
        guard let dir = container,
              let data = try? Data(contentsOf: dir.appendingPathComponent(stateFile)),
              let state = try? JSONDecoder().decode(WidgetNowPlaying.self, from: data) else { return nil }
        let image = state.hasArtwork ? UIImage(contentsOfFile: dir.appendingPathComponent(artworkFile).path) : nil
        return (state, image)
    }
}

struct NowPlayingEntry: TimelineEntry {
    var date: Date
    var track: WidgetNowPlaying?
    var artwork: UIImage?

    static let sample = NowPlayingEntry(
        date: Date(),
        track: WidgetNowPlaying(videoId: "", title: "Titre en cours", artist: "Artiste", isPlaying: true, hasArtwork: false),
        artwork: nil
    )
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(current() ?? .sample)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // The app asks for a new one at each change; nothing to schedule.
        completion(Timeline(entries: [current() ?? NowPlayingEntry(date: Date())], policy: .never))
    }

    private func current() -> NowPlayingEntry? {
        guard let found = SharedStore.read() else { return nil }
        return NowPlayingEntry(date: Date(), track: found.0, artwork: found.1)
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                inline
            case .accessoryRectangular:
                rectangular
            case .systemMedium:
                medium
            default:
                small
            }
        }
        .widgetURL(URL(string: "bitchord://nowplaying"))
    }

    private var title: String { entry.track?.title ?? "BitChord" }
    private var artist: String { entry.track?.artist ?? "Rien en cours de lecture" }
    private var stateGlyph: String { entry.track?.isPlaying == true ? "waveform" : "pause.fill" }

    @ViewBuilder private var cover: some View {
        if let artwork = entry.artwork {
            Image(uiImage: artwork).resizable().aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [Color(red: 0.98, green: 0.24, blue: 0.33), Color(red: 0.55, green: 0.1, blue: 0.4)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Image(systemName: "music.note").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white.opacity(0.85)) }
        }
    }

    private var small: some View {
        ZStack(alignment: .bottomLeading) {
            cover
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 1) {
                Image(systemName: stateGlyph)
                    .font(.system(size: 11, weight: .bold))
                    .padding(.bottom, 3)
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                Text(artist).font(.system(size: 12)).opacity(0.8).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(12)
        }
        .containerBackground(for: .widget) { Color.black }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            cover
                .frame(width: 118, height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Label(entry.track?.isPlaying == true ? "En cours" : "En pause", systemImage: stateGlyph)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(title).font(.system(size: 17, weight: .bold)).lineLimit(2)
                Text(artist).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .containerBackground(for: .widget) {
            ZStack {
                Color.black
                if let artwork = entry.artwork {
                    Image(uiImage: artwork).resizable().aspectRatio(contentMode: .fill).blur(radius: 30).opacity(0.55)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var rectangular: some View {
        HStack(spacing: 6) {
            Image(systemName: stateGlyph).font(.system(size: 14, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).lineLimit(1)
                Text(artist).font(.caption).lineLimit(1)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Label(entry.track == nil ? "BitChord" : "\(title) · \(artist)", systemImage: "music.note")
            .containerBackground(for: .widget) { Color.clear }
    }
}

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BitChordNowPlaying", provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("En cours de lecture")
        .description("Le titre que joue BitChord. Touchez pour ouvrir le lecteur.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

@main
struct BitChordWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
    }
}
