import AppKit
import QuartzCore

protocol ImageCanvasViewDelegate: AnyObject {
    func imageCanvasDidDoubleClick(_ view: ImageCanvasView)
    func imageCanvasDidRequestNext(_ view: ImageCanvasView)
    func imageCanvasDidRequestPrevious(_ view: ImageCanvasView)
    func imageCanvas(_ view: ImageCanvasView, didDropURLs urls: [URL])
    func imageCanvas(_ view: ImageCanvasView, didUpdateZoom zoomPercent: Int, isFit: Bool)
    func imageCanvasDidUpdateLayout(_ view: ImageCanvasView)
    func imageCanvas(_ view: ImageCanvasView, didClickRedEyeAtNormalizedTopLeft point: CGPoint)
}

final class ImageCanvasView: NSView {
    weak var delegate: ImageCanvasViewDelegate?

    private let imageLayer = CALayer()
    private var decodedImage: DecodedImage?
    private var currentTransform = ImageTransform()

    private var isFitToWindow: Bool = true
    private var zoomScale: CGFloat = 1.0 // Display points per image point (1.0 = 1:1 points)
    private var panOffset: CGPoint = .zero

    // Dragging state
    private var isDragging: Bool = false
    private var lastDragPoint: NSPoint = .zero

    // Trackpad swipe navigation cooldown
    private var swipeAccumulatorX: CGFloat = 0
    private var lastSwipeTriggerTime: TimeInterval = 0

    // Animated image playback
    private var animationTimer: Timer?
    private var currentFrameIndex: Int = 0

    private let minZoom: CGFloat = 0.05
    private let maxZoom: CGFloat = 20.0

    /// Extra breathing padding around the fitted image (used in crop mode so edge handles are easy to grab)
    var fitPadding: CGFloat = 0 {
        didSet {
            if isFitToWindow {
                updateLayerLayout(animated: false)
            }
        }
    }

    var isRedEyeClickMode: Bool = false {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }

    private var filteredPreviewImage: CGImage?

    var currentCGImage: CGImage? {
        decodedImage?.firstFrame
    }

    var orientedImagePixelSize: CGSize {
        orientedPixelSize()
    }

    /// The visible rect of the oriented image in this view's coordinate space (bottom-left origin).
    var displayedImageRect: CGRect {
        let size = orientedPixelSize()
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = currentDisplayScale()
        let w = size.width * scale
        let h = size.height * scale
        let cx = bounds.midX + panOffset.x
        let cy = bounds.midY + panOffset.y
        return CGRect(x: cx - w / 2.0, y: cy - h / 2.0, width: w, height: h)
    }

    var isZoomedIn: Bool {
        !isFitToWindow && zoomScale > fitScale() * 1.01
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    deinit {
        stopAnimation()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor
        layer?.masksToBounds = true

        imageLayer.contentsGravity = .resize
        imageLayer.magnificationFilter = .trilinear
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)

        registerForDraggedTypes([.fileURL])
    }

    override var acceptsFirstResponder: Bool { false }

    override func layout() {
        super.layout()
        updateLayerLayout(animated: false)
    }

    func display(_ decoded: DecodedImage?, transform: ImageTransform, crossfade: Bool = false) {
        stopAnimation()
        decodedImage = decoded
        filteredPreviewImage = nil
        currentTransform = transform
        isFitToWindow = true
        panOffset = .zero
        currentFrameIndex = 0

        if crossfade {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.28
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            imageLayer.add(transition, forKey: "slideshowFade")
        } else {
            imageLayer.removeAnimation(forKey: "slideshowFade")
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = decoded?.firstFrame
        CATransaction.commit()

        updateLayerLayout(animated: false)

        if let decoded = decoded, decoded.isAnimated {
            startAnimation(for: decoded)
        }
    }

    func clear() {
        display(nil, transform: ImageTransform(), crossfade: false)
    }

    func setFilteredPreviewImage(_ cgImage: CGImage?) {
        filteredPreviewImage = cgImage
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage ?? decodedImage?.firstFrame
        CATransaction.commit()
    }

    func applyTransform(_ transform: ImageTransform, animated: Bool = true) {
        currentTransform = transform
        if isFitToWindow {
            panOffset = .zero
        }
        updateLayerLayout(animated: animated)
    }

    // MARK: - Zoom Controls

    func zoomToFit(animated: Bool = true) {
        isFitToWindow = true
        panOffset = .zero
        updateLayerLayout(animated: animated)
    }

    func zoomActualSize() {
        guard decodedImage != nil else { return }
        let backing = window?.backingScaleFactor ?? 2.0
        // 100% = crisp 1 image pixel per physical screen pixel (1.0 / backingScaleFactor in points)
        // Wait: on macOS 100% actual pixels is 1/backingScaleFactor, or 1.0 pt. Let's use 1.0/backingScaleFactor if > fitScale, else 1.0 pt so zooming to 1:1 is always crisp.
        let oneToOnePixels = 1.0 / backing
        isFitToWindow = false
        zoomScale = max(minZoom, min(maxZoom, oneToOnePixels))
        panOffset = .zero
        updateLayerLayout(animated: true)
    }

    func toggleFitAndActual() {
        if isFitToWindow {
            let backing = window?.backingScaleFactor ?? 2.0
            let target = max(1.0 / backing, fitScale() * 1.6)
            isFitToWindow = false
            zoomScale = min(maxZoom, target)
            panOffset = .zero
            updateLayerLayout(animated: true)
        } else {
            zoomToFit()
        }
    }

    func zoomIn(around anchor: CGPoint? = nil) {
        zoomBy(factor: 1.25, around: anchor, animated: true)
    }

    func zoomOut(around anchor: CGPoint? = nil) {
        zoomBy(factor: 0.8, around: anchor, animated: true)
    }

    private func zoomBy(factor: CGFloat, around anchor: CGPoint?, animated: Bool) {
        guard decodedImage != nil else { return }
        let current = currentDisplayScale()
        let next = max(minZoom, min(maxZoom, current * factor))

        // If zooming out close to fit scale, snap cleanly to fit
        let fit = fitScale()
        if factor < 1.0 && next <= fit * 1.03 && current > fit * 1.03 {
            isFitToWindow = true
            panOffset = .zero
            updateLayerLayout(animated: animated)
            return
        }

        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let focus = anchor ?? center
        let ratio = next / current

        // Keep the point under the cursor stationary while zooming
        let dx = focus.x - (center.x + panOffset.x)
        let dy = focus.y - (center.y + panOffset.y)
        panOffset.x = focus.x - center.x - dx * ratio
        panOffset.y = focus.y - center.y - dy * ratio

        isFitToWindow = false
        zoomScale = next
        clampPanOffset()
        updateLayerLayout(animated: animated)
    }

    // MARK: - Geometry

    private func rawPixelSize() -> CGSize {
        guard let cg = decodedImage?.firstFrame else { return .zero }
        return CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
    }

    private func orientedPixelSize() -> CGSize {
        let raw = rawPixelSize()
        return currentTransform.swapsDimensions ? CGSize(width: raw.height, height: raw.width) : raw
    }

    private func fitScale() -> CGFloat {
        let size = orientedPixelSize()
        let availW = max(1, bounds.width - fitPadding * 2)
        let availH = max(1, bounds.height - fitPadding * 2)
        guard size.width > 0, size.height > 0, availW > 0, availH > 0 else { return 1.0 }
        let scaleX = availW / size.width
        let scaleY = availH / size.height
        let fit = min(scaleX, scaleY)
        // Avoid blowing up tiny icons (<200px) massively beyond crisp point size
        if max(size.width, size.height) < 200 {
            return min(fit, 1.0)
        }
        return fit
    }

    private func currentDisplayScale() -> CGFloat {
        isFitToWindow ? fitScale() : zoomScale
    }

    private func clampPanOffset() {
        let size = orientedPixelSize()
        let scale = currentDisplayScale()
        let renderedW = size.width * scale
        let renderedH = size.height * scale

        let maxOffsetX = max(0, (renderedW - bounds.width) / 2.0)
        let maxOffsetY = max(0, (renderedH - bounds.height) / 2.0)

        panOffset.x = max(-maxOffsetX, min(maxOffsetX, panOffset.x))
        panOffset.y = max(-maxOffsetY, min(maxOffsetY, panOffset.y))
    }

    private func updateLayerLayout(animated: Bool) {
        guard let decoded = decodedImage else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.bounds = .zero
            imageLayer.transform = CATransform3DIdentity
            CATransaction.commit()
            delegate?.imageCanvas(self, didUpdateZoom: 100, isFit: true)
            return
        }

        let rawW = CGFloat(decoded.firstFrame.width)
        let rawH = CGFloat(decoded.firstFrame.height)
        let scale = currentDisplayScale()

        if !isFitToWindow {
            clampPanOffset()
        }

        // Sharp nearest-neighbor when zoomed very far into small pixel art, smooth trilinear otherwise
        imageLayer.magnificationFilter = scale >= 3.0 ? .nearest : .trilinear

        var cat = CATransform3DIdentity
        if currentTransform.flipHorizontal {
            cat = CATransform3DScale(cat, -1, 1, 1)
        }
        if currentTransform.flipVertical {
            cat = CATransform3DScale(cat, 1, -1, 1)
        }
        if currentTransform.rotationDegrees != 0 {
            // Core Animation on macOS (non-flipped layer) rotates counter-clockwise for positive radians
            let radians = -CGFloat(currentTransform.rotationDegrees) * .pi / 180.0
            cat = CATransform3DRotate(cat, radians, 0, 0, 1)
        }

        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }

        imageLayer.bounds = CGRect(x: 0, y: 0, width: rawW * scale, height: rawH * scale)
        imageLayer.position = CGPoint(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)
        imageLayer.transform = cat
        CATransaction.commit()

        let backing = window?.backingScaleFactor ?? 2.0
        let zoomPercent = Int((scale * backing * 100.0).rounded())
        delegate?.imageCanvas(self, didUpdateZoom: max(1, zoomPercent), isFit: isFitToWindow)
        delegate?.imageCanvasDidUpdateLayout(self)
    }

    // MARK: - Animated Image Playback

    private func startAnimation(for decoded: DecodedImage) {
        stopAnimation()
        guard decoded.frames.count > 1 else { return }
        scheduleNextFrame(for: decoded)
    }

    private func scheduleNextFrame(for decoded: DecodedImage) {
        let delay = decoded.durations[currentFrameIndex % decoded.durations.count]
        animationTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self, self.decodedImage === decoded else { return }
            self.currentFrameIndex = (self.currentFrameIndex + 1) % decoded.frames.count
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.imageLayer.contents = decoded.frames[self.currentFrameIndex]
            CATransaction.commit()
            self.scheduleNextFrame(for: decoded)
        }
    }

    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    // MARK: - Mouse & Trackpad Interactions

    override func resetCursorRects() {
        super.resetCursorRects()
        if isRedEyeClickMode {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isRedEyeClickMode {
            let viewPt = convert(event.locationInWindow, from: nil)
            if let rootLayer = layer {
                let layerPt = imageLayer.convert(viewPt, from: rootLayer)
                let b = imageLayer.bounds
                if b.width > 0, b.height > 0, b.contains(layerPt) {
                    let nx = max(0, min(1, layerPt.x / b.width))
                    let ny = max(0, min(1, 1.0 - (layerPt.y / b.height)))
                    delegate?.imageCanvas(self, didClickRedEyeAtNormalizedTopLeft: CGPoint(x: nx, y: ny))
                }
            }
            return
        }

        if event.clickCount == 2 {
            delegate?.imageCanvasDidDoubleClick(self)
            return
        }

        if isZoomedIn {
            isDragging = true
            lastDragPoint = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.push()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let pt = convert(event.locationInWindow, from: nil)
        panOffset.x += pt.x - lastDragPoint.x
        panOffset.y += pt.y - lastDragPoint.y
        lastDragPoint = pt
        clampPanOffset()
        updateLayerLayout(animated: false)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            NSCursor.pop()
        }
    }

    override func magnify(with event: NSEvent) {
        guard decodedImage != nil else { return }
        let anchor = convert(event.locationInWindow, from: nil)
        let factor = max(0.5, min(2.0, 1.0 + event.magnification))
        zoomBy(factor: factor, around: anchor, animated: false)
    }

    override func scrollWheel(with event: NSEvent) {
        guard decodedImage != nil else { return }

        let anchor = convert(event.locationInWindow, from: nil)

        // Mouse scroll wheel (discrete) OR Command-scroll zooms in/out like Windows Photo Viewer
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) {
            let delta = event.scrollingDeltaY
            if abs(delta) > 0.01 {
                let step: CGFloat = delta > 0 ? 1.12 : (1.0 / 1.12)
                zoomBy(factor: step, around: anchor, animated: false)
            }
            return
        }

        // Trackpad precise scrolling:
        if isZoomedIn {
            // Pan smoothly when zoomed in
            panOffset.x += event.scrollingDeltaX * 1.4
            panOffset.y -= event.scrollingDeltaY * 1.4
            clampPanOffset()
            updateLayerLayout(animated: false)
        } else {
            // Two-finger horizontal swipe to navigate previous / next
            if event.phase == .began {
                swipeAccumulatorX = 0
            }
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && event.momentumPhase == [] {
                swipeAccumulatorX += event.scrollingDeltaX
                let now = CACurrentMediaTime()
                let threshold: CGFloat = 55.0
                if abs(swipeAccumulatorX) >= threshold && (now - lastSwipeTriggerTime) > 0.32 {
                    lastSwipeTriggerTime = now
                    if swipeAccumulatorX < 0 {
                        delegate?.imageCanvasDidRequestNext(self)
                    } else {
                        delegate?.imageCanvasDidRequestPrevious(self)
                    }
                    swipeAccumulatorX = 0
                }
            }
            if event.phase == .ended || event.phase == .cancelled {
                swipeAccumulatorX = 0
            }
        }
    }

    // MARK: - Drag & Drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        delegate?.imageCanvas(self, didDropURLs: urls)
        return true
    }
}
