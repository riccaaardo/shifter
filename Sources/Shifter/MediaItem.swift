import Foundation
import CoreGraphics

enum MediaKind: Equatable {
    case image
    case video
}

struct MediaItem: Equatable, Hashable {
    let url: URL
    let kind: MediaKind
    let fileName: String
    let fileExtension: String

    init(url: URL, kind: MediaKind) {
        self.url = url.standardizedFileURL
        self.kind = kind
        self.fileName = url.lastPathComponent
        self.fileExtension = url.pathExtension.lowercased()
    }

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "gif",
        "tiff", "tif", "bmp", "ico", "avif", "jxl", "jp2",
        "psd", "tga", "icns", "svg",
        // Camera RAW formats supported natively by macOS ImageIO
        "dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "raf", "pef", "srw"
    ]

    static let animatedCapableExtensions: Set<String> = [
        "gif", "webp", "png", "apng", "heics", "avif"
    ]

    static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v"
    ]

    static func kind(for url: URL) -> MediaKind? {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) {
            return .image
        }
        if videoExtensions.contains(ext) {
            return .video
        }
        return nil
    }

    static func from(url: URL) -> MediaItem? {
        guard let kind = kind(for: url) else { return nil }
        return MediaItem(url: url, kind: kind)
    }
}

struct ImageTransform: Equatable {
    /// Clockwise rotation in degrees: 0, 90, 180, or 270
    var rotationDegrees: Int = 0
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false

    var isIdentity: Bool {
        rotationDegrees == 0 && !flipHorizontal && !flipVertical
    }

    mutating func rotateRight() {
        rotationDegrees = (rotationDegrees + 90) % 360
    }

    mutating func rotateLeft() {
        rotationDegrees = (rotationDegrees + 270) % 360
    }

    mutating func toggleFlipHorizontal() {
        flipHorizontal.toggle()
    }

    mutating func toggleFlipVertical() {
        flipVertical.toggle()
    }

    mutating func reset() {
        rotationDegrees = 0
        flipHorizontal = false
        flipVertical = false
    }

    var swapsDimensions: Bool {
        rotationDegrees == 90 || rotationDegrees == 270
    }
}

struct MediaMetadata: Equatable {
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var fileSizeBytes: Int64 = 0
    var formatLabel: String = ""
    var frameCount: Int = 1
    var videoDuration: TimeInterval? = nil
    var cameraInfo: String? = nil
    var dateTaken: String? = nil

    var formattedDimensions: String {
        guard pixelWidth > 0 && pixelHeight > 0 else { return "" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    var formattedFileSize: String {
        guard fileSizeBytes > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }

    var formattedDuration: String? {
        guard let duration = videoDuration, duration.isFinite, duration >= 0 else { return nil }
        let totalSeconds = Int(duration.rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

final class DecodedImage {
    let frames: [CGImage]
    let durations: [TimeInterval]
    let metadata: MediaMetadata
    let estimatedBytes: Int

    var firstFrame: CGImage { frames[0] }
    var isAnimated: Bool { frames.count > 1 }

    init(frames: [CGImage], durations: [TimeInterval], metadata: MediaMetadata) {
        self.frames = frames
        self.durations = durations
        self.metadata = metadata
        self.estimatedBytes = frames.reduce(0) { acc, img in
            acc + (img.bytesPerRow * img.height)
        }
    }
}
