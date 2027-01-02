import Foundation
import CoreGraphics

/// A manual red-eye correction spot in normalized top-left image coordinates (0..1).
struct RedEyePoint: Codable, Equatable {
    var x: Double
    var y: Double
    /// Radius relative to min(width, height), e.g. 0.025
    var radius: Double
}

struct PhotoAdjustments: Codable, Equatable {
    // Light
    var exposure: Double = 0.0          // -2.0 ... 2.0
    var brightness: Double = 0.0        // -0.4 ... 0.4
    var contrast: Double = 1.0          // 0.5 ... 1.5
    var highlights: Double = 0.0        // -1.0 ... 1.0 (negative recovers highlights)
    var shadows: Double = 0.0           // -1.0 ... 1.0 (positive lifts shadows)

    // Color
    var saturation: Double = 1.0        // 0.0 ... 2.0
    var vibrance: Double = 0.0          // -1.0 ... 1.0
    var warmth: Double = 0.0            // -1.0 ... 1.0 (cooler ... warmer)
    var tint: Double = 0.0              // -1.0 ... 1.0 (green ... magenta)
    var hue: Double = 0.0               // -180 ... 180 degrees

    // Detail & Effects
    var sharpness: Double = 0.0         // 0.0 ... 2.0
    var noiseReduction: Double = 0.0    // 0.0 ... 1.0
    var vignette: Double = 0.0          // 0.0 ... 2.0
    var blackAndWhite: Double = 0.0     // 0.0 ... 1.0

    // Auto & Red-Eye
    var autoEnhance: Bool = false
    var autoRedEye: Bool = false
    var manualRedEyePoints: [RedEyePoint] = []

    var isIdentity: Bool {
        abs(exposure) < 0.001 &&
        abs(brightness) < 0.001 &&
        abs(contrast - 1.0) < 0.001 &&
        abs(highlights) < 0.001 &&
        abs(shadows) < 0.001 &&
        abs(saturation - 1.0) < 0.001 &&
        abs(vibrance) < 0.001 &&
        abs(warmth) < 0.001 &&
        abs(tint) < 0.001 &&
        abs(hue) < 0.05 &&
        abs(sharpness) < 0.001 &&
        abs(noiseReduction) < 0.001 &&
        abs(vignette) < 0.001 &&
        abs(blackAndWhite) < 0.001 &&
        !autoEnhance &&
        !autoRedEye &&
        manualRedEyePoints.isEmpty
    }

    /// Returns a copy stripped of photo-specific manual red-eye coordinates, suitable for saving in a reusable preset.
    func forPreset() -> PhotoAdjustments {
        var copy = self
        copy.manualRedEyePoints = []
        return copy
    }

    /// Human-readable summary of non-default adjustments.
    var summaryText: String {
        var parts: [String] = []
        if autoEnhance { parts.append("Auto") }
        if autoRedEye { parts.append("Auto occhi rossi") }
        if abs(exposure) >= 0.01 { parts.append(String(format: "Esposizione %+.2f", exposure)) }
        if abs(brightness) >= 0.01 { parts.append(String(format: "Luminosità %+.2f", brightness)) }
        if abs(contrast - 1.0) >= 0.01 { parts.append(String(format: "Contrasto %.2f", contrast)) }
        if abs(highlights) >= 0.01 { parts.append(String(format: "Alte luci %+.2f", highlights)) }
        if abs(shadows) >= 0.01 { parts.append(String(format: "Ombre %+.2f", shadows)) }
        if abs(saturation - 1.0) >= 0.01 { parts.append(String(format: "Saturazione %.2f", saturation)) }
        if abs(vibrance) >= 0.01 { parts.append(String(format: "Vividezza %+.2f", vibrance)) }
        if abs(warmth) >= 0.01 { parts.append(String(format: "Calore %+.2f", warmth)) }
        if abs(tint) >= 0.01 { parts.append(String(format: "Tinta %+.2f", tint)) }
        if abs(hue) >= 0.5 { parts.append(String(format: "Tonalità %+.0f°", hue)) }
        if sharpness >= 0.01 { parts.append(String(format: "Nitidezza %.2f", sharpness)) }
        if noiseReduction >= 0.01 { parts.append(String(format: "Rid. rumore %.2f", noiseReduction)) }
        if vignette >= 0.01 { parts.append(String(format: "Vignettatura %.2f", vignette)) }
        if blackAndWhite >= 0.01 { parts.append(String(format: "B&N %.0f%%", blackAndWhite * 100)) }
        return parts.isEmpty ? "Nessuna regolazione attiva" : parts.joined(separator: " · ")
    }
}

struct AdjustmentPreset: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var adjustments: PhotoAdjustments
    var isBuiltIn: Bool

    init(id: UUID = UUID(), name: String, adjustments: PhotoAdjustments, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.adjustments = adjustments.forPreset()
        self.isBuiltIn = isBuiltIn
    }
}

final class PresetStore {
    static let shared = PresetStore()

    private(set) var userPresets: [AdjustmentPreset] = []

    let builtInPresets: [AdjustmentPreset] = {
        var vivid = PhotoAdjustments()
        vivid.contrast = 1.08
        vivid.saturation = 1.24
        vivid.vibrance = 0.35
        vivid.sharpness = 0.25

        var warm = PhotoAdjustments()
        warm.warmth = 0.32
        warm.vibrance = 0.18
        warm.shadows = 0.12
        warm.contrast = 1.04

        var cool = PhotoAdjustments()
        cool.warmth = -0.28
        cool.tint = -0.06
        cool.contrast = 1.06
        cool.saturation = 1.08

        var cinema = PhotoAdjustments()
        cinema.contrast = 1.15
        cinema.highlights = -0.25
        cinema.shadows = 0.18
        cinema.saturation = 0.88
        cinema.warmth = 0.12
        cinema.vignette = 0.55

        var bw = PhotoAdjustments()
        bw.blackAndWhite = 1.0
        bw.contrast = 1.16
        bw.sharpness = 0.30
        bw.vignette = 0.25

        var crisp = PhotoAdjustments()
        crisp.contrast = 1.06
        crisp.sharpness = 0.75
        crisp.highlights = -0.15
        crisp.shadows = 0.15

        return [
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!, name: "Vivido", adjustments: vivid, isBuiltIn: true),
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!, name: "Caldo", adjustments: warm, isBuiltIn: true),
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!, name: "Freddo", adjustments: cool, isBuiltIn: true),
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!, name: "Cinematografico", adjustments: cinema, isBuiltIn: true),
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!, name: "Bianco e Nero", adjustments: bw, isBuiltIn: true),
            AdjustmentPreset(id: UUID(uuidString: "11111111-1111-1111-1111-111111111106")!, name: "Nitido", adjustments: crisp, isBuiltIn: true)
        ]
    }()

    var allPresets: [AdjustmentPreset] {
        userPresets + builtInPresets
    }

    private var storeURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Shifter/presets.json")
    }

    private init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode([AdjustmentPreset].self, from: data) else {
            userPresets = []
            return
        }
        userPresets = decoded.map {
            AdjustmentPreset(id: $0.id, name: $0.name, adjustments: $0.adjustments, isBuiltIn: false)
        }
    }

    private func persist() {
        let url = storeURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(userPresets) {
            try? data.write(to: url, options: .atomic)
        }
    }

    @discardableResult
    func savePreset(name: String, adjustments: PhotoAdjustments) -> AdjustmentPreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Preset" : trimmed
        let cleanAdj = adjustments.forPreset()

        if let idx = userPresets.firstIndex(where: { $0.name.caseInsensitiveCompare(finalName) == .orderedSame }) {
            userPresets[idx].name = finalName
            userPresets[idx].adjustments = cleanAdj
            persist()
            return userPresets[idx]
        }

        let preset = AdjustmentPreset(name: finalName, adjustments: cleanAdj, isBuiltIn: false)
        userPresets.insert(preset, at: 0)
        persist()
        return preset
    }

    func deletePreset(id: UUID) {
        userPresets.removeAll { $0.id == id }
        persist()
    }
}
