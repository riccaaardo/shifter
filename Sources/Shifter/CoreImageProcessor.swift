import CoreImage
import CoreGraphics
import Foundation

final class CoreImageProcessor {
    static let shared = CoreImageProcessor()

    private let context: CIContext
    private let renderQueue = DispatchQueue(label: "com.riccardo.shifter.ci", qos: .userInteractive)
    private let outputColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    // Cached preview base image for ultra-fast 60fps slider updates
    private let cacheLock = NSLock()
    private var cachedBaseKey: ObjectIdentifier?
    private var cachedPreviewCI: CIImage?

    private init() {
        let workingCS = CGColorSpace(name: CGColorSpace.extendedSRGB) ?? CGColorSpaceCreateDeviceRGB()
        self.context = CIContext(options: [
            .workingColorSpace: workingCS,
            .outputColorSpace: outputColorSpace,
            .cacheIntermediates: true,
            .useSoftwareRenderer: false
        ])
    }

    /// Prepares or retrieves a GPU-friendly downscaled CIImage (~1800px max side) for instant interactive slider previews.
    private func previewCIImage(for cgImage: CGImage) -> CIImage {
        let key = ObjectIdentifier(cgImage)
        cacheLock.lock()
        if cachedBaseKey == key, let existing = cachedPreviewCI {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()

        let base = CIImage(cgImage: cgImage)
        let maxSide = max(cgImage.width, cgImage.height)
        let targetMax: CGFloat = 1800.0
        let preview: CIImage
        if CGFloat(maxSide) > targetMax {
            let scale = targetMax / CGFloat(maxSide)
            if let scaleFilter = CIFilter(name: "CILanczosScaleTransform") {
                scaleFilter.setValue(base, forKey: kCIInputImageKey)
                scaleFilter.setValue(scale, forKey: kCIInputScaleKey)
                scaleFilter.setValue(1.0, forKey: kCIInputAspectRatioKey)
                preview = scaleFilter.outputImage ?? base.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            } else {
                preview = base.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            }
        } else {
            preview = base
        }

        cacheLock.lock()
        cachedBaseKey = key
        cachedPreviewCI = preview
        cacheLock.unlock()
        return preview
    }

    func clearPreviewCache() {
        cacheLock.lock()
        cachedBaseKey = nil
        cachedPreviewCI = nil
        cacheLock.unlock()
    }

    /// Asynchronous fast preview render for interactive sliders.
    func renderPreview(
        cgImage: CGImage,
        adjustments: PhotoAdjustments,
        completion: @escaping (CGImage?) -> Void
    ) {
        if adjustments.isIdentity {
            DispatchQueue.main.async { completion(cgImage) }
            return
        }

        renderQueue.async { [weak self] in
            guard let self = self else { return }
            let ci = self.previewCIImage(for: cgImage)
            let filtered = self.apply(adjustments, to: ci)
            let result = self.context.createCGImage(filtered, from: ci.extent, format: .RGBA8, colorSpace: self.outputColorSpace)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    /// Synchronous full-resolution render (used when saving a photo or during batch processing).
    func renderFullResolution(cgImage: CGImage, transform: ImageTransform, adjustments: PhotoAdjustments) -> CGImage? {
        guard let oriented = ImageCache.shared.renderTransformedCGImage(cgImage, transform: transform) else {
            return nil
        }
        if adjustments.isIdentity {
            return oriented
        }

        let ci = CIImage(cgImage: oriented)
        let filtered = apply(adjustments, to: ci)
        return context.createCGImage(filtered, from: ci.extent, format: .RGBA8, colorSpace: outputColorSpace)
    }

    // MARK: - CoreImage Filter Chain

    func apply(_ adj: PhotoAdjustments, to input: CIImage) -> CIImage {
        var img = input
        let extent = input.extent

        // 1. Apple Photos Auto-Enhance (if enabled)
        if adj.autoEnhance {
            let filters = img.autoAdjustmentFilters(options: [
                .enhance: true,
                .redEye: false
            ])
            for filter in filters {
                filter.setValue(img, forKey: kCIInputImageKey)
                if let out = filter.outputImage {
                    img = out
                }
            }
        }

        // 2. Automatic Red-Eye Reduction (Apple CoreImage face/eye detector)
        if adj.autoRedEye {
            let redEyeFilters = img.autoAdjustmentFilters(options: [
                .enhance: false,
                .redEye: true
            ])
            for filter in redEyeFilters {
                filter.setValue(img, forKey: kCIInputImageKey)
                if let out = filter.outputImage {
                    img = out
                }
            }
        }

        // 3. Manual Red-Eye Spots (click-to-fix on eyes)
        if !adj.manualRedEyePoints.isEmpty {
            img = applyManualRedEye(points: adj.manualRedEyePoints, to: img, extent: extent)
        }

        // 4. Exposure
        if abs(adj.exposure) >= 0.001, let f = CIFilter(name: "CIExposureAdjust") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.exposure, forKey: kCIInputEVKey)
            if let out = f.outputImage { img = out }
        }

        // 5. Highlights & Shadows
        if abs(adj.highlights) >= 0.001 || abs(adj.shadows) >= 0.001 {
            if let f = CIFilter(name: "CIHighlightShadowAdjust") {
                f.setValue(img, forKey: kCIInputImageKey)
                // inputHighlightAmount: 1.0 = neutral, 0.0 = maximum highlight recovery
                let hlAmount = adj.highlights < 0 ? max(0.0, 1.0 + adj.highlights) : 1.0
                f.setValue(hlAmount, forKey: "inputHighlightAmount")
                f.setValue(adj.shadows, forKey: "inputShadowAmount")
                if let out = f.outputImage { img = out }
            }
            // If user pushes highlights positive (+0..+1), gently lift bright tones via CIToneCurve
            if adj.highlights > 0.001, let curve = CIFilter(name: "CIToneCurve") {
                let lift = min(0.18, adj.highlights * 0.18)
                curve.setValue(img, forKey: kCIInputImageKey)
                curve.setValue(CIVector(x: 0.0, y: 0.0), forKey: "inputPoint0")
                curve.setValue(CIVector(x: 0.25, y: 0.25), forKey: "inputPoint1")
                curve.setValue(CIVector(x: 0.5, y: 0.5 + lift * 0.25), forKey: "inputPoint2")
                curve.setValue(CIVector(x: 0.75, y: min(0.98, 0.75 + lift)), forKey: "inputPoint3")
                curve.setValue(CIVector(x: 1.0, y: 1.0), forKey: "inputPoint4")
                if let out = curve.outputImage { img = out }
            }
        }

        // 6. Brightness, Contrast, Saturation
        if abs(adj.brightness) >= 0.001 || abs(adj.contrast - 1.0) >= 0.001 || abs(adj.saturation - 1.0) >= 0.001 {
            if let f = CIFilter(name: "CIColorControls") {
                f.setValue(img, forKey: kCIInputImageKey)
                f.setValue(adj.brightness, forKey: kCIInputBrightnessKey)
                f.setValue(adj.contrast, forKey: kCIInputContrastKey)
                f.setValue(adj.saturation, forKey: kCIInputSaturationKey)
                if let out = f.outputImage { img = out }
            }
        }

        // 7. Vibrance
        if abs(adj.vibrance) >= 0.001, let f = CIFilter(name: "CIVibrance") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.vibrance, forKey: "inputAmount")
            if let out = f.outputImage { img = out }
        }

        // 8. Warmth (Temperature) & Tint
        if abs(adj.warmth) >= 0.001 || abs(adj.tint) >= 0.001, let f = CIFilter(name: "CITemperatureAndTint") {
            f.setValue(img, forKey: kCIInputImageKey)
            // Neutral 6500K; lower targetNeutral warms the image, higher cools it
            let temp = 6500.0 - adj.warmth * 2600.0
            let tintVal = adj.tint * 65.0
            f.setValue(CIVector(x: 6500, y: 0), forKey: "inputNeutral")
            f.setValue(CIVector(x: CGFloat(temp), y: CGFloat(tintVal)), forKey: "inputTargetNeutral")
            if let out = f.outputImage { img = out }
        }

        // 9. Hue
        if abs(adj.hue) >= 0.05, let f = CIFilter(name: "CIHueAdjust") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.hue * .pi / 180.0, forKey: kCIInputAngleKey)
            if let out = f.outputImage { img = out }
        }

        // 10. Black & White blend (0..1)
        if adj.blackAndWhite >= 0.001 {
            if let mono = CIFilter(name: "CIPhotoEffectMono") {
                mono.setValue(img, forKey: kCIInputImageKey)
                if let monoOut = mono.outputImage {
                    if adj.blackAndWhite >= 0.999 {
                        img = monoOut
                    } else if let blend = CIFilter(name: "CIDissolveTransition") {
                        blend.setValue(img, forKey: kCIInputImageKey)
                        blend.setValue(monoOut, forKey: kCIInputTargetImageKey)
                        blend.setValue(adj.blackAndWhite, forKey: kCIInputTimeKey)
                        if let out = blend.outputImage { img = out }
                    }
                }
            }
        }

        // 11. Noise Reduction
        if adj.noiseReduction >= 0.001, let f = CIFilter(name: "CINoiseReduction") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.noiseReduction * 0.08, forKey: "inputNoiseLevel")
            f.setValue(0.4, forKey: kCIInputSharpnessKey)
            if let out = f.outputImage { img = out.cropped(to: extent) }
        }

        // 12. Sharpness
        if adj.sharpness >= 0.001, let f = CIFilter(name: "CISharpenLuminance") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.sharpness * 0.9, forKey: kCIInputSharpnessKey)
            if let out = f.outputImage { img = out.cropped(to: extent) }
        }

        // 13. Vignette
        if adj.vignette >= 0.001, let f = CIFilter(name: "CIVignette") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(adj.vignette * 1.4, forKey: kCIInputIntensityKey)
            f.setValue(1.5, forKey: kCIInputRadiusKey)
            if let out = f.outputImage { img = out.cropped(to: extent) }
        }

        return img.cropped(to: extent)
    }

    // MARK: - Manual Red-Eye Spot Correction

    private func applyManualRedEye(points: [RedEyePoint], to input: CIImage, extent: CGRect) -> CIImage {
        // Build a red-neutralized version of the image:
        // Replace excessive red channel with balanced (G + B) * 0.5, darkened slightly for natural pupils
        // while keeping bright white specular reflections intact.
        guard let matrix = CIFilter(name: "CIColorMatrix") else { return input }
        matrix.setValue(input, forKey: kCIInputImageKey)
        // New R = 0.10*R + 0.45*G + 0.45*B (removes unnatural red flash glow cleanly!)
        matrix.setValue(CIVector(x: 0.10, y: 0.45, z: 0.45, w: 0), forKey: "inputRVector")
        matrix.setValue(CIVector(x: 0.0, y: 0.88, z: 0.0, w: 0), forKey: "inputGVector")
        matrix.setValue(CIVector(x: 0.0, y: 0.0, z: 0.88, w: 0), forKey: "inputBVector")
        matrix.setValue(CIVector(x: 0.0, y: 0.0, z: 0.0, w: 1.0), forKey: "inputAVector")
        guard let neutralized = matrix.outputImage else { return input }

        let minDim = min(extent.width, extent.height)
        var current = input

        for pt in points {
            let cx = extent.minX + CGFloat(pt.x) * extent.width
            // CoreImage uses bottom-left origin while RedEyePoint uses top-left origin
            let cy = extent.maxY - CGFloat(pt.y) * extent.height
            let radius = max(6.0, CGFloat(pt.radius) * minDim)

            guard let grad = CIFilter(name: "CIRadialGradient") else { continue }
            grad.setValue(CIVector(x: cx, y: cy), forKey: "inputCenter")
            grad.setValue(radius * 0.55, forKey: "inputRadius0")
            grad.setValue(radius, forKey: "inputRadius1")
            grad.setValue(CIColor(red: 1, green: 1, blue: 1, alpha: 1), forKey: "inputColor0")
            grad.setValue(CIColor(red: 0, green: 0, blue: 0, alpha: 0), forKey: "inputColor1")

            guard let mask = grad.outputImage?.cropped(to: extent),
                  let blend = CIFilter(name: "CIBlendWithMask") else { continue }
            blend.setValue(neutralized, forKey: kCIInputImageKey)
            blend.setValue(current, forKey: kCIInputBackgroundImageKey)
            blend.setValue(mask, forKey: kCIInputMaskImageKey)
            if let out = blend.outputImage {
                current = out.cropped(to: extent)
            }
        }
        return current
    }
}
