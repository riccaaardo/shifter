import AppKit
import ImageIO
import AVFoundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

final class ImageCache {
    static let shared = ImageCache()

    private let decodeQueue = DispatchQueue(label: "com.riccardo.shifter.decode", qos: .userInitiated, attributes: .concurrent)
    private let thumbQueue = DispatchQueue(label: "com.riccardo.shifter.thumbs", qos: .utility, attributes: .concurrent)
    private let lock = NSLock()

    // Bounded LRU cache for full decoded images
    private var fullCache: [URL: DecodedImage] = [:]
    private var fullLRU: [URL] = []
    private var currentFullBytes: Int = 0
    private let maxFullBytes: Int = 280 * 1024 * 1024 // ~280 MB
    private let maxFullCount: Int = 9

    // In-flight requests deduplication
    private var inFlightFull: [URL: [(DecodedImage?) -> Void]] = [:]

    // Thumbnail cache
    private let thumbCache = NSCache<NSURL, NSImage>()
    private var inFlightThumbs: [URL: [(NSImage?) -> Void]] = [:]

    private init() {
        thumbCache.countLimit = 350
        thumbCache.totalCostLimit = 64 * 1024 * 1024
    }

    func invalidate(url: URL) {
        lock.lock()
        if let removed = fullCache.removeValue(forKey: url) {
            currentFullBytes = max(0, currentFullBytes - removed.estimatedBytes)
            fullLRU.removeAll { $0 == url }
        }
        lock.unlock()
        thumbCache.removeObject(forKey: url as NSURL)
    }

    func clearAll() {
        lock.lock()
        fullCache.removeAll()
        fullLRU.removeAll()
        currentFullBytes = 0
        lock.unlock()
        thumbCache.removeAllObjects()
    }

    // MARK: - Full Image Loading

    func cachedImage(for url: URL) -> DecodedImage? {
        lock.lock()
        defer { lock.unlock() }
        guard let img = fullCache[url] else { return nil }
        touchLRU(url)
        return img
    }

    func loadImage(for item: MediaItem, completion: @escaping (DecodedImage?) -> Void) {
        guard item.kind == .image else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        let url = item.url

        lock.lock()
        if let cached = fullCache[url] {
            touchLRU(url)
            lock.unlock()
            DispatchQueue.main.async { completion(cached) }
            return
        }

        if inFlightFull[url] != nil {
            inFlightFull[url]?.append(completion)
            lock.unlock()
            return
        }
        inFlightFull[url] = [completion]
        lock.unlock()

        decodeQueue.async { [weak self] in
            self?.decodeImage(item: item) { decoded in
                guard let self = self else { return }
                self.lock.lock()
                if let decoded = decoded {
                    self.storeFull(decoded, for: url)
                }
                let callbacks = self.inFlightFull.removeValue(forKey: url) ?? []
                self.lock.unlock()

                DispatchQueue.main.async {
                    for cb in callbacks {
                        cb(decoded)
                    }
                }
            }
        }
    }

    func prefetch(items: [MediaItem]) {
        for item in items where item.kind == .image {
            let url = item.url
            lock.lock()
            let alreadyCached = fullCache[url] != nil || inFlightFull[url] != nil
            lock.unlock()
            if !alreadyCached {
                loadImage(for: item) { _ in }
            }
        }
    }

    private func touchLRU(_ url: URL) {
        if let idx = fullLRU.firstIndex(of: url) {
            fullLRU.remove(at: idx)
        }
        fullLRU.append(url)
    }

    private func storeFull(_ image: DecodedImage, for url: URL) {
        if let existing = fullCache[url] {
            currentFullBytes = max(0, currentFullBytes - existing.estimatedBytes)
        }
        fullCache[url] = image
        currentFullBytes += image.estimatedBytes
        touchLRU(url)

        while (fullLRU.count > maxFullCount || currentFullBytes > maxFullBytes) && fullLRU.count > 1 {
            let oldest = fullLRU.removeFirst()
            if let evicted = fullCache.removeValue(forKey: oldest) {
                currentFullBytes = max(0, currentFullBytes - evicted.estimatedBytes)
            }
        }
    }

    private func decodeImage(item: MediaItem, done: @escaping (DecodedImage?) -> Void) {
        let url = item.url
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        let extLabel = item.fileExtension.uppercased()

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]

        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) {
            let count = CGImageSourceGetCount(source)
            let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
            var meta = extractMetadata(from: props, fileSize: fileSize, formatLabel: extLabel, frameCount: count)

            let isAnimatedFormat = MediaItem.animatedCapableExtensions.contains(item.fileExtension) && count > 1

            if isAnimatedFormat {
                let maxFrames = min(count, 180)
                var frames: [CGImage] = []
                var durations: [TimeInterval] = []
                frames.reserveCapacity(maxFrames)
                durations.reserveCapacity(maxFrames)

                let frameOpts: [CFString: Any] = [
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceShouldCache: true
                ]

                for i in 0..<maxFrames {
                    if let cg = CGImageSourceCreateImageAtIndex(source, i, frameOpts as CFDictionary) {
                        frames.append(cg)
                        durations.append(frameDuration(source: source, index: i))
                    }
                }

                if let first = frames.first {
                    meta.pixelWidth = first.width
                    meta.pixelHeight = first.height
                    meta.frameCount = frames.count
                    done(DecodedImage(frames: frames, durations: durations, metadata: meta))
                    return
                }
            }

            // Static image: decode with EXIF orientation applied cleanly via ImageIO
            let rawW = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            let maxSide = max(rawW, rawH)
            let capPixels = 10000

            var cgImage: CGImage?
            if maxSide > 0 {
                let targetMax = min(maxSide, capPixels)
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: targetMax
                ]
                cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
            }

            if cgImage == nil {
                let imgOpts: [CFString: Any] = [
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceShouldCache: true
                ]
                cgImage = CGImageSourceCreateImageAtIndex(source, 0, imgOpts as CFDictionary)
            }

            if let cg = cgImage {
                meta.pixelWidth = cg.width
                meta.pixelHeight = cg.height
                meta.frameCount = 1
                done(DecodedImage(frames: [cg], durations: [0], metadata: meta))
                return
            }
        }

        // Fallback for SVG or exotic formats via QuickLookThumbnailing
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 2048, height: 2048),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            if let cg = rep?.cgImage {
                let meta = MediaMetadata(
                    pixelWidth: cg.width,
                    pixelHeight: cg.height,
                    fileSizeBytes: fileSize,
                    formatLabel: extLabel,
                    frameCount: 1
                )
                done(DecodedImage(frames: [cg], durations: [0], metadata: meta))
            } else {
                done(nil)
            }
        }
    }

    private func extractMetadata(from props: [CFString: Any], fileSize: Int64, formatLabel: String, frameCount: Int) -> MediaMetadata {
        var meta = MediaMetadata(
            pixelWidth: (props[kCGImagePropertyPixelWidth] as? Int) ?? 0,
            pixelHeight: (props[kCGImagePropertyPixelHeight] as? Int) ?? 0,
            fileSizeBytes: fileSize,
            formatLabel: formatLabel,
            frameCount: frameCount
        )

        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let model = model, !model.isEmpty {
                if let make = make, !make.isEmpty, !model.lowercased().hasPrefix(make.lowercased()) {
                    meta.cameraInfo = "\(make) \(model)"
                } else {
                    meta.cameraInfo = model
                }
            }
        }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let dateStr = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                meta.dateTaken = dateStr
            }
        }

        return meta
    }

    private func frameDuration(source: CGImageSource, index: Int) -> TimeInterval {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return 0.1
        }
        var delay: Double?

        if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
        } else if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
            delay = (webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                ?? (webp[kCGImagePropertyWebPDelayTime] as? Double)
        } else if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            delay = (png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
                ?? (png[kCGImagePropertyAPNGDelayTime] as? Double)
        }

        if let d = delay, d >= 0.015 {
            return d
        }
        return 0.1
    }

    // MARK: - Video Metadata

    func loadVideoMetadata(for item: MediaItem, completion: @escaping (MediaMetadata) -> Void) {
        let url = item.url
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0

        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let cmDuration = (try? await asset.load(.duration)) ?? .invalid
            let duration = CMTimeGetSeconds(cmDuration)
            var width = 0
            var height = 0
            if let tracks = try? await asset.loadTracks(withMediaType: .video),
               let track = tracks.first,
               let naturalSize = try? await track.load(.naturalSize),
               let preferredTransform = try? await track.load(.preferredTransform) {
                let size = naturalSize.applying(preferredTransform)
                width = Int(abs(size.width).rounded())
                height = Int(abs(size.height).rounded())
            }
            let meta = MediaMetadata(
                pixelWidth: width,
                pixelHeight: height,
                fileSizeBytes: fileSize,
                formatLabel: item.fileExtension.uppercased(),
                frameCount: 1,
                videoDuration: duration.isFinite ? duration : nil
            )
            await MainActor.run {
                completion(meta)
            }
        }
    }

    // MARK: - Thumbnails (for Filmstrip)

    func loadThumbnail(for item: MediaItem, maxPixelSize: CGFloat = 180, completion: @escaping (NSImage?) -> Void) {
        let url = item.url
        if let cached = thumbCache.object(forKey: url as NSURL) {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        lock.lock()
        if inFlightThumbs[url] != nil {
            inFlightThumbs[url]?.append(completion)
            lock.unlock()
            return
        }
        inFlightThumbs[url] = [completion]
        lock.unlock()

        thumbQueue.async { [weak self] in
            self?.generateThumbnail(item: item, maxPixelSize: maxPixelSize) { image in
                guard let self = self else { return }
                if let image = image {
                    self.thumbCache.setObject(image, forKey: url as NSURL)
                }
                self.lock.lock()
                let callbacks = self.inFlightThumbs.removeValue(forKey: url) ?? []
                self.lock.unlock()

                DispatchQueue.main.async {
                    for cb in callbacks {
                        cb(image)
                    }
                }
            }
        }
    }

    private func generateThumbnail(item: MediaItem, maxPixelSize: CGFloat, done: @escaping (NSImage?) -> Void) {
        let url = item.url

        if item.kind == .video {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            let time = CMTime(seconds: 0.2, preferredTimescale: 600)
            if let cg = try? generator.copyCGImage(at: time, actualTime: nil) {
                done(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                return
            }
            if let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) {
                done(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                return
            }
            done(nil)
            return
        }

        if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize)
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                done(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
                return
            }
        }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: maxPixelSize, height: maxPixelSize),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
            if let cg = rep?.cgImage {
                done(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            } else {
                done(nil)
            }
        }
    }

    // MARK: - Save, Crop & Resize Images

    static let writableExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "bmp"]

    func canOverwrite(url: URL) -> Bool {
        Self.writableExtensions.contains(url.pathExtension.lowercased())
    }

    func uniqueCopyURL(for originalURL: URL, suffix: String) -> URL {
        let dir = originalURL.deletingLastPathComponent()
        let stem = originalURL.deletingPathExtension().lastPathComponent
        let origExt = originalURL.pathExtension.lowercased()
        let targetExt = Self.writableExtensions.contains(origExt) ? origExt : "png"

        let fm = FileManager.default
        var candidate = dir.appendingPathComponent("\(stem)_\(suffix).\(targetExt)")
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)_\(suffix)_\(counter).\(targetExt)")
            counter += 1
        }
        return candidate
    }

    func saveCGImage(_ cgImage: CGImage, to url: URL) throws {
        let ext = url.pathExtension.lowercased()
        let utType: UTType
        switch ext {
        case "jpg", "jpeg": utType = .jpeg
        case "png": utType = .png
        case "heic", "heif": utType = .heic
        case "tiff", "tif": utType = .tiff
        case "bmp": utType = .bmp
        default:
            throw NSError(
                domain: "Shifter",
                code: 11,
                userInfo: [NSLocalizedDescriptionKey: "Formato .\(ext) non sovrascrivibile direttamente — usa Salva copia"]
            )
        }

        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            throw NSError(domain: "Shifter", code: 11, userInfo: [NSLocalizedDescriptionKey: "Formato non supportato per il salvataggio"])
        }

        var props: [CFString: Any] = [:]
        if utType == .jpeg || utType == .heic {
            props[kCGImageDestinationLossyCompressionQuality] = 0.92
        }
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "Shifter", code: 12, userInfo: [NSLocalizedDescriptionKey: "Errore durante il salvataggio del file"])
        }
        invalidate(url: url)
    }

    func saveTransformedImage(cgImage: CGImage, transform: ImageTransform, to url: URL) throws {
        guard let rendered = renderTransformedCGImage(cgImage, transform: transform) else {
            throw NSError(domain: "Shifter", code: 10, userInfo: [NSLocalizedDescriptionKey: "Impossibile elaborare l'immagine"])
        }
        try saveCGImage(rendered, to: url)
    }

    /// Crops `cgImage` (after applying `transform`) using a normalized top-left rect (0..1).
    func cropImage(_ cgImage: CGImage, transform: ImageTransform, normalizedTopLeftRect rect: CGRect) -> CGImage? {
        guard let oriented = renderTransformedCGImage(cgImage, transform: transform) else {
            return nil
        }

        let w = CGFloat(oriented.width)
        let h = CGFloat(oriented.height)

        let clampedX = max(0, min(w - 1, (rect.origin.x * w).rounded()))
        let clampedY = max(0, min(h - 1, (rect.origin.y * h).rounded()))
        let maxW = w - clampedX
        let maxH = h - clampedY
        let clampedW = max(1, min(maxW, (rect.size.width * w).rounded()))
        let clampedH = max(1, min(maxH, (rect.size.height * h).rounded()))

        let pixelRect = CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
        return oriented.cropping(to: pixelRect)
    }

    /// Resizes `cgImage` (after applying `transform`) to exact pixel dimensions with high-quality interpolation.
    func resizeImage(_ cgImage: CGImage, transform: ImageTransform, targetWidth: Int, targetHeight: Int) -> CGImage? {
        guard targetWidth >= 1, targetHeight >= 1,
              let oriented = renderTransformedCGImage(cgImage, transform: transform) else {
            return nil
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.draw(oriented, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return ctx.makeImage()
    }

    func renderTransformedCGImage(_ image: CGImage, transform: ImageTransform) -> CGImage? {
        if transform.isIdentity { return image }

        let origW = image.width
        let origH = image.height
        let outW = transform.swapsDimensions ? origH : origW
        let outH = transform.swapsDimensions ? origW : origH

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high
        ctx.translateBy(x: CGFloat(outW) / 2.0, y: CGFloat(outH) / 2.0)

        if transform.flipHorizontal {
            ctx.scaleBy(x: -1, y: 1)
        }
        if transform.flipVertical {
            ctx.scaleBy(x: 1, y: -1)
        }

        // CoreGraphics positive angle is counter-clockwise; rotationDegrees is clockwise
        let radians = -CGFloat(transform.rotationDegrees) * .pi / 180.0
        ctx.rotate(by: radians)

        ctx.draw(image, in: CGRect(x: -CGFloat(origW) / 2.0, y: -CGFloat(origH) / 2.0, width: CGFloat(origW), height: CGFloat(origH)))
        return ctx.makeImage()
    }
}
