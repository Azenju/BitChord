import AVKit
import UIKit
import SwiftUI

struct NowPlayingView: View {
    enum Panel { case artwork, lyrics, queue }

    @EnvironmentObject private var player: PlayerModel
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var panel: Panel = .artwork

    var body: some View {
        ZStack {
            Backdrop(url: player.current?.thumbnailURL)
            VStack(spacing: 0) {
                Capsule()
                    .fill(.white.opacity(0.4))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 16)

                Group {
                    switch panel {
                    case .artwork: artwork
                    case .lyrics: LyricsPanel()
                    case .queue: QueuePanel()
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.spring(duration: 0.4), value: panel)

                if panel != .artwork { compactTitle.padding(.bottom, 8) }
                if panel == .artwork { titleRow.padding(.bottom, 18) }
                Scrubber(position: player.position, duration: player.duration) { player.seek(to: $0) }
                transport.padding(.vertical, 22)
                bottomBar.padding(.bottom, 12)
            }
            .padding(.horizontal, 28)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var artwork: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            Artwork(url: player.current?.thumbnailURL, cornerRadius: 12)
                .frame(width: side, height: side)
                .scaleEffect(player.isPlaying ? 1 : 0.82)
                .shadow(color: .black.opacity(player.isPlaying ? 0.45 : 0.25), radius: player.isPlaying ? 30 : 14, y: 12)
                .animation(.spring(duration: 0.5, bounce: 0.3), value: player.isPlaying)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var titleRow: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "")
                    .font(.title3.bold())
                    .lineLimit(1)
                Text(player.current?.artist ?? "")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                if let label = player.streamLabel {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.white.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            likeButton
            if let song = player.current { SongMenu(song: song).foregroundStyle(.white) }
        }
    }

    private var compactTitle: some View {
        HStack(spacing: 12) {
            Artwork(url: player.current?.thumbnailURL, cornerRadius: 6).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 1) {
                Text(player.current?.title ?? "").font(.headline).lineLimit(1)
                Text(player.current?.artist ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer(minLength: 0)
            likeButton
        }
    }

    private var likeButton: some View {
        Button {
            if let song = player.current { library.toggleLike(song) }
        } label: {
            let liked = player.current.map { library.isLiked($0) } ?? false
            Image(systemName: liked ? "heart.fill" : "heart")
                .font(.title3)
                .foregroundStyle(liked ? Theme.accent : .white.opacity(0.85))
                .frame(width: 36, height: 36)
        }
    }

    private var transport: some View {
        HStack {
            Spacer()
            Button { player.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 34)) }
            Spacer()
            Button { player.togglePlay() } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView().controlSize(.large).tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 52))
                    }
                }
                .frame(width: 64, height: 64)
            }
            Spacer()
            Button { player.next() } label: { Image(systemName: "forward.fill").font(.system(size: 34)) }
            Spacer()
        }
        .buttonStyle(.plain)
    }

    private var bottomBar: some View {
        HStack {
            panelButton(.lyrics, icon: "quote.bubble")
            Spacer()
            AirPlayButton().frame(width: 44, height: 44)
            Spacer()
            panelButton(.queue, icon: "list.bullet")
        }
        .font(.title3)
        .padding(.horizontal, 24)
    }

    private func panelButton(_ target: Panel, icon: String) -> some View {
        Button {
            panel = panel == target ? .artwork : target
        } label: {
            Image(systemName: panel == target ? "\(icon).fill" : icon)
                .frame(width: 44, height: 44)
                .background(panel == target ? Color.white.opacity(0.2) : .clear, in: Circle())
        }
        .buttonStyle(.plain)
    }
}

/// The artwork, blown up and blurred, slowly turning: the Android app's
/// mesh-gradient backdrop, approximated.
private struct Backdrop: View {
    let url: URL?
    @State private var turning = false

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height) * 1.6
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color(white: 0.12)
            }
            .frame(width: side, height: side)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .blur(radius: 70)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .overlay(Color.black.opacity(0.35))
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.linear(duration: 90).repeatForever(autoreverses: false)) { turning = true }
        }
    }
}

struct Scrubber: View {
    let position: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @State private var dragValue: Double?

    var body: some View {
        let value = dragValue ?? position
        let fraction = duration > 0 ? min(max(value / duration, 0), 1) : 0
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white.opacity(dragValue == nil ? 0.75 : 1))
                        .frame(width: geo.size.width * fraction)
                }
                .frame(height: dragValue == nil ? 7 : 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard duration > 0 else { return }
                            dragValue = min(max(gesture.location.x / geo.size.width, 0), 1) * duration
                        }
                        .onEnded { _ in
                            if let dragValue { onSeek(dragValue) }
                            dragValue = nil
                        }
                )
                .animation(.spring(duration: 0.25), value: dragValue == nil)
            }
            .frame(height: 24)
            HStack {
                Text(formatTime(value))
                Spacer()
                Text("-" + formatTime(max(duration - value, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
        }
    }
}

private struct LyricsPanel: View {
    @EnvironmentObject private var player: PlayerModel

    private var activeLine: Int {
        player.lyrics.last { $0.time <= player.position + 0.3 }?.id ?? -1
    }

    var body: some View {
        switch player.lyricsState {
        case .loading, .idle:
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            Text("Pas de paroles synchronisées pour ce titre.")
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded:
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(player.lyrics) { line in
                            let active = line.id == activeLine
                            Text(line.text.isEmpty ? "♪" : line.text)
                                .font(.system(size: 30, weight: .bold))
                                .foregroundStyle(.white.opacity(active ? 1 : 0.35))
                                .scaleEffect(active ? 1 : 0.96, anchor: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .animation(.spring(duration: 0.5), value: active)
                                .id(line.id)
                                .onTapGesture { player.seek(to: line.time) }
                        }
                    }
                    .padding(.vertical, 160)
                }
                .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .onChange(of: activeLine) { _, line in
                    withAnimation(.spring(duration: 0.6)) { proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: 0.35)) }
                }
                .onAppear { proxy.scrollTo(activeLine, anchor: UnitPoint(x: 0, y: 0.35)) }
            }
        }
    }
}

private struct QueuePanel: View {
    @EnvironmentObject private var player: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("À suivre").font(.headline)
                Spacer()
                Button { player.shuffleUpNext() } label: { Image(systemName: "shuffle") }
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                        .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.6) : Theme.accent)
                }
                .padding(.leading, 12)
            }
            List {
                ForEach(player.upNext, id: \.offset) { entry in
                    SongRow(song: entry.element)
                        .listRowBackground(Color.clear)
                        .onTapGesture { player.jump(to: entry.offset) }
                        .swipeActions {
                            Button(role: .destructive) { player.removeFromQueue(at: entry.offset) } label: {
                                Label("Retirer", systemImage: "trash")
                            }
                        }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(Theme.accent)
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
