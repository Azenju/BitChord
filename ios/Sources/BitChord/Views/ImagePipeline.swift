import SwiftUI
import UIKit
import ImageIO
import CoreImage

/// Every picture the app draws goes through here: fetched once (URLCache keeps
/// the bytes), decoded off the main thread at no more than the size it is
/// shown at, and kept decoded in memory, so a row scrolled back into view
/// draws at once instead of decoding again on the main thread mid-scroll.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    /// Large enough for the player's sleeve on a Pro Max (440 pt at 3x).
    static let maxPixel: CGFloat = 1600

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 160 << 20
        cache.countLimit = 600
        return cache
    }()
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    private init() {}

    private static func key(_ url: URL, blur: CGFloat) -> String {
        blur > 0 ? "\(url.absoluteString)#blur\(blur)" : url.absoluteString
    }

    /// The decoded picture if it is already in memory: cheap enough for a body.
    func cached(_ url: URL, blur: CGFloat = 0) -> UIImage? {
        cache.object(forKey: Self.key(url, blur: blur) as NSString)
    }

    /// The picture, decoded and ready to draw. `blur` is the Gaussian sigma as a
    /// fraction of the picture's longer side: the blurred copy is made once, small,
    /// instead of being blurred again on every frame it moves.
    func image(for url: URL, blur: CGFloat = 0) async -> UIImage? {
        let key = Self.key(url, blur: blur)
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let task: Task<UIImage?, Never> = lock.withLock {
            if let running = inFlight[key] { return running }
            let created = Task.detached(priority: .userInitiated) { [self] () async -> UIImage? in
                let image = await self.make(url, blur: blur)
                if let image { self.store(image, key: key) }
                self.lock.withLock { self.inFlight[key] = nil }
                return image
            }
            inFlight[key] = created
            return created
        }
        return await task.value
    }

    private let copies = NSCache<UIImage, UIImage>()

    /// A picture already in hand (the player's sleeve), blurred once, small,
    /// off the main thread; kept as long as the picture is.
    func blurredCopy(of image: UIImage, sigma: CGFloat = 0.06) async -> UIImage? {
        if let hit = copies.object(forKey: image) { return hit }
        let result = await Task.detached(priority: .userInitiated) { Self.blurred(image, sigma: sigma) }.value
        if let result { copies.setObject(result, forKey: image) }
        return result
    }

    private func store(_ image: UIImage, key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 1 << 20
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func make(_ url: URL, blur: CGFloat) async -> UIImage? {
        if blur > 0 {
            guard let base = await image(for: url) else { return nil }
            return Self.blurred(base, sigma: blur)
        }
        let data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else {
            data = try? await URLSession.shared.data(from: url).0
        }
        guard let data else { return nil }
        return Self.decode(data)
    }

    /// Decoded now, here, rather than lazily on the main thread at first draw.
    static func decode(_ data: Data, maxPixel: CGFloat = ImagePipeline.maxPixel) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(data: data)?.preparingForDisplay()
    }

    /// A small blurred copy (240 px on its longer side): drawn stretched, it
    /// reads the same as a live blur and costs nothing once made.
    private static func blurred(_ image: UIImage, sigma: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let side: CGFloat = 240
        let scale = min(1, side / max(input.extent.width, input.extent.height, 1))
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = small.extent.integral
        let output = small.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(sigma * max(extent.width, extent.height)))
            .cropped(to: extent)
        guard let result = ciContext.createCGImage(output, from: extent) else { return nil }
        return UIImage(cgImage: result)
    }
}

private struct ImageLoadFailed: Error {}

/// AsyncImage, through ImagePipeline: a picture already in memory is there on
/// the first frame (no flash when a row comes back into view), and nothing is
/// decoded on the main thread.
/// `content` must draw something for every phase (a `Color.clear` at least):
/// the loading task hangs off it, and a view that is not there never starts it.
struct CachedAsyncImage<Content: View>: View {
    private let url: URL?
    private let blur: CGFloat
    private let transaction: Transaction
    private let content: (AsyncImagePhase) -> Content
    @State private var loaded: Loaded?

    private struct Loaded {
        let url: URL
        let image: UIImage?
    }

    init(url: URL?, blur: CGFloat = 0, transaction: Transaction = Transaction(),
         @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.blur = blur
        self.transaction = transaction
        self.content = content
    }

    init<I: View, P: View>(url: URL?, @ViewBuilder content: @escaping (Image) -> I,
                           @ViewBuilder placeholder: @escaping () -> P) where Content == ImageOrPlaceholder<I, P> {
        self.url = url
        self.blur = 0
        self.transaction = Transaction()
        self.content = { ImageOrPlaceholder(phase: $0, content: content, placeholder: placeholder) }
    }

    var body: some View {
        content(phase)
            .task(id: url) { await load() }
    }

    private var phase: AsyncImagePhase {
        guard let url else { return .empty }
        if let hit = ImagePipeline.shared.cached(url, blur: blur) { return .success(Image(uiImage: hit)) }
        if let loaded, loaded.url == url {
            if let image = loaded.image { return .success(Image(uiImage: image)) }
            return .failure(ImageLoadFailed())
        }
        return .empty
    }

    private func load() async {
        guard let url, ImagePipeline.shared.cached(url, blur: blur) == nil else { return }
        let image = await ImagePipeline.shared.image(for: url, blur: blur)
        guard !Task.isCancelled else { return }
        await MainActor.run {
            withTransaction(transaction) { loaded = Loaded(url: url, image: image) }
        }
    }
}

/// The picture once it is in, the placeholder until then.
struct ImageOrPlaceholder<I: View, P: View>: View {
    let phase: AsyncImagePhase
    let content: (Image) -> I
    let placeholder: () -> P

    var body: some View {
        if case .success(let image) = phase {
            content(image)
        } else {
            placeholder()
        }
    }
}
