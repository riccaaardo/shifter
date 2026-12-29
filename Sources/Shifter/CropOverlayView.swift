import AppKit

enum CropSaveMode {
    case saveCopy
    case overwrite
}

enum CropAspectPreset: Int, CaseIterable {
    case free = 0
    case original
    case square
    case fourThree
    case sixteenNine
    case threeTwo

    var title: String {
        switch self {
        case .free: return "Libero"
        case .original: return "Originale"
        case .square: return "1:1"
        case .fourThree: return "4:3"
        case .sixteenNine: return "16:9"
        case .threeTwo: return "3:2"
        }
    }

    func ratio(originalPixelSize: CGSize) -> CGFloat? {
        switch self {
        case .free: return nil
        case .original:
            guard originalPixelSize.height > 0 else { return nil }
            return originalPixelSize.width / originalPixelSize.height
        case .square: return 1.0
        case .fourThree: return 4.0 / 3.0
        case .sixteenNine: return 16.0 / 9.0
        case .threeTwo: return 3.0 / 2.0
        }
    }
}

protocol CropToolbarViewDelegate: AnyObject {
    func cropToolbar(_ view: CropToolbarView, didSelectPreset preset: CropAspectPreset)
    func cropToolbarDidTapCancel()
    func cropToolbarDidTapOverwrite()
    func cropToolbarDidTapSaveCopy()
}

/// Docked bottom bar displayed in place of ControlBarView while cropping (zero image overlap).
final class CropToolbarView: NSView {
    weak var delegate: CropToolbarViewDelegate?

    private let backgroundView = NSVisualEffectView()
    private let topBorder = NSView()
    private let titleLabel = NSTextField(labelWithString: "Ritaglio")
    private let presetControl = NSSegmentedControl()
    private let cancelButton = NSButton(title: "Annulla", target: nil, action: nil)
    private let overwriteButton = NSButton(title: "Sovrascrivi", target: nil, action: nil)
    private let saveCopyButton = NSButton(title: "Salva copia", target: nil, action: nil)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .withinWindow
        backgroundView.state = .active
        backgroundView.appearance = NSAppearance(named: .darkAqua)
        addSubview(backgroundView)

        topBorder.translatesAutoresizingMaskIntoConstraints = false
        topBorder.wantsLayer = true
        topBorder.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        addSubview(topBorder)

        titleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        presetControl.segmentCount = CropAspectPreset.allCases.count
        presetControl.trackingMode = .selectOne
        presetControl.segmentStyle = .rounded
        presetControl.controlSize = .regular
        for preset in CropAspectPreset.allCases {
            presetControl.setLabel(preset.title, forSegment: preset.rawValue)
        }
        presetControl.selectedSegment = CropAspectPreset.free.rawValue
        presetControl.target = self
        presetControl.action = #selector(presetChanged)
        presetControl.translatesAutoresizingMaskIntoConstraints = false
        addSubview(presetControl)

        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .regular
        cancelButton.target = self
        cancelButton.action = #selector(tapCancel)

        overwriteButton.bezelStyle = .rounded
        overwriteButton.controlSize = .regular
        overwriteButton.target = self
        overwriteButton.action = #selector(tapOverwrite)

        saveCopyButton.bezelStyle = .rounded
        saveCopyButton.controlSize = .regular
        saveCopyButton.bezelColor = .controlAccentColor
        saveCopyButton.target = self
        saveCopyButton.action = #selector(tapSaveCopy)

        let rightStack = NSStackView(views: [cancelButton, overwriteButton, saveCopyButton])
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 8
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rightStack)

        let topBorderHeight = topBorder.heightAnchor.constraint(equalToConstant: 1)
        topBorderHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorderHeight,

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            presetControl.centerXAnchor.constraint(equalTo: centerXAnchor),
            presetControl.centerYAnchor.constraint(equalTo: centerYAnchor),
            presetControl.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            presetControl.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -12),

            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    func configure(canOverwrite: Bool) {
        presetControl.selectedSegment = CropAspectPreset.free.rawValue
        overwriteButton.isEnabled = canOverwrite
        overwriteButton.toolTip = canOverwrite
            ? "Sovrascrive il file originale"
            : "Questo formato non supporta la sovrascrittura diretta — usa Salva copia"
    }

    @objc private func presetChanged() {
        guard let preset = CropAspectPreset(rawValue: presetControl.selectedSegment) else { return }
        delegate?.cropToolbar(self, didSelectPreset: preset)
    }

    @objc private func tapCancel() { delegate?.cropToolbarDidTapCancel() }
    @objc private func tapOverwrite() { delegate?.cropToolbarDidTapOverwrite() }
    @objc private func tapSaveCopy() { delegate?.cropToolbarDidTapSaveCopy() }
}

protocol CropOverlayViewDelegate: AnyObject {
    func cropOverlayDidCancel(_ view: CropOverlayView)
    func cropOverlay(_ view: CropOverlayView, didConfirmNormalizedRect rect: CGRect, mode: CropSaveMode)
}

final class CropOverlayView: NSView {
    weak var delegate: CropOverlayViewDelegate?

    private enum DragHandle {
        case none
        case move
        case topLeft, top, topRight
        case right, bottomRight, bottom
        case bottomLeft, left
    }

    private var imageRect: CGRect = .zero
    private var imagePixelSize: CGSize = .zero
    private var canOverwrite: Bool = true

    /// Normalized crop rect in top-left origin coordinates (0..1)
    private var normalizedCrop: CGRect = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
    private var selectedPreset: CropAspectPreset = .free

    private var activeHandle: DragHandle = .none
    private var dragStartPoint: NSPoint = .zero
    private var dragStartCropRect: CGRect = .zero
    private var trackingArea: NSTrackingArea?

    private let minCropPoints: CGFloat = 24.0
    private let handleHitRadius: CGFloat = 14.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    func beginCropping(imageRect: CGRect, pixelSize: CGSize, canOverwrite: Bool) {
        self.imageRect = imageRect
        self.imagePixelSize = pixelSize
        self.canOverwrite = canOverwrite
        self.selectedPreset = .free
        self.normalizedCrop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        needsDisplay = true
    }

    func updateImageRect(_ rect: CGRect, pixelSize: CGSize) {
        self.imageRect = rect
        self.imagePixelSize = pixelSize
        needsDisplay = true
    }

    func applyPreset(_ preset: CropAspectPreset) {
        selectedPreset = preset
        guard let ratio = preset.ratio(originalPixelSize: imagePixelSize),
              imageRect.width > 0, imageRect.height > 0 else {
            needsDisplay = true
            return
        }

        let current = currentCropViewRect()
        let center = CGPoint(x: current.midX, y: current.midY)
        var targetW = current.width
        var targetH = targetW / ratio

        if targetH > current.height {
            targetH = current.height
            targetW = targetH * ratio
        }

        if targetW < imageRect.width * 0.25 && targetH < imageRect.height * 0.25 {
            let maxW = imageRect.width * 0.85
            let maxH = imageRect.height * 0.85
            targetW = maxW
            targetH = targetW / ratio
            if targetH > maxH {
                targetH = maxH
                targetW = targetH * ratio
            }
        }

        var rect = CGRect(x: center.x - targetW / 2, y: center.y - targetH / 2, width: targetW, height: targetH)
        rect = clampRect(rect, inside: imageRect)
        setNormalizedCrop(fromViewRect: rect)
        needsDisplay = true
    }

    func triggerConfirm(mode: CropSaveMode = .saveCopy) {
        if mode == .overwrite && !canOverwrite {
            delegate?.cropOverlay(self, didConfirmNormalizedRect: normalizedCrop, mode: .saveCopy)
            return
        }
        delegate?.cropOverlay(self, didConfirmNormalizedRect: normalizedCrop, mode: mode)
    }

    func triggerCancel() {
        delegate?.cropOverlayDidCancel(self)
    }

    // MARK: - Coordinate Conversion

    private func currentCropViewRect() -> CGRect {
        guard imageRect.width > 0, imageRect.height > 0 else { return .zero }
        let x = imageRect.minX + normalizedCrop.minX * imageRect.width
        let w = normalizedCrop.width * imageRect.width
        let h = normalizedCrop.height * imageRect.height
        let y = imageRect.maxY - (normalizedCrop.minY + normalizedCrop.height) * imageRect.height
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func setNormalizedCrop(fromViewRect rect: CGRect) {
        guard imageRect.width > 0, imageRect.height > 0 else { return }
        let nx = max(0, min(1, (rect.minX - imageRect.minX) / imageRect.width))
        let ny = max(0, min(1, (imageRect.maxY - rect.maxY) / imageRect.height))
        let nw = max(0.001, min(1 - nx, rect.width / imageRect.width))
        let nh = max(0.001, min(1 - ny, rect.height / imageRect.height))
        normalizedCrop = CGRect(x: nx, y: ny, width: nw, height: nh)
    }

    private func currentCropPixelSize() -> (Int, Int) {
        let pw = max(1, Int((normalizedCrop.width * imagePixelSize.width).rounded()))
        let ph = max(1, Int((normalizedCrop.height * imagePixelSize.height).rounded()))
        return (pw, ph)
    }

    private func clampRect(_ rect: CGRect, inside container: CGRect) -> CGRect {
        var r = rect
        r.size.width = min(r.width, container.width)
        r.size.height = min(r.height, container.height)
        if r.minX < container.minX { r.origin.x = container.minX }
        if r.maxX > container.maxX { r.origin.x = container.maxX - r.width }
        if r.minY < container.minY { r.origin.y = container.minY }
        if r.maxY > container.maxY { r.origin.y = container.maxY - r.height }
        return r
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let cropRect = currentCropViewRect()
        guard cropRect.width > 0, cropRect.height > 0 else { return }

        // 1. Darken everything outside cropRect using even-odd fill
        let maskPath = NSBezierPath(rect: bounds)
        maskPath.appendRect(cropRect)
        maskPath.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.58).setFill()
        maskPath.fill()

        // 2. Subtle rule-of-thirds grid inside cropRect
        NSColor.white.withAlphaComponent(0.32).setStroke()
        let gridPath = NSBezierPath()
        gridPath.lineWidth = 0.8
        for i in 1...2 {
            let frac = CGFloat(i) / 3.0
            let gx = cropRect.minX + cropRect.width * frac
            gridPath.move(to: NSPoint(x: gx, y: cropRect.minY))
            gridPath.line(to: NSPoint(x: gx, y: cropRect.maxY))

            let gy = cropRect.minY + cropRect.height * frac
            gridPath.move(to: NSPoint(x: cropRect.minX, y: gy))
            gridPath.line(to: NSPoint(x: cropRect.maxX, y: gy))
        }
        gridPath.stroke()

        // 3. Crisp white outline
        NSColor.white.withAlphaComponent(0.95).setStroke()
        let border = NSBezierPath(rect: cropRect)
        border.lineWidth = 1.5
        border.stroke()

        // 4. Bold L-shaped corner brackets & edge pills
        drawHandles(around: cropRect)

        // 5. Live pixel dimension badge
        drawDimensionBadge(for: cropRect)
    }

    private func drawHandles(around rect: CGRect) {
        let arm = min(18.0, min(rect.width, rect.height) * 0.28)
        let thickness: CGFloat = 3.2

        NSColor.white.setStroke()
        let corners = NSBezierPath()
        corners.lineWidth = thickness
        corners.lineCapStyle = .square

        // Top-left
        corners.move(to: NSPoint(x: rect.minX, y: rect.maxY - arm))
        corners.line(to: NSPoint(x: rect.minX, y: rect.maxY))
        corners.line(to: NSPoint(x: rect.minX + arm, y: rect.maxY))

        // Top-right
        corners.move(to: NSPoint(x: rect.maxX - arm, y: rect.maxY))
        corners.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        corners.line(to: NSPoint(x: rect.maxX, y: rect.maxY - arm))

        // Bottom-left
        corners.move(to: NSPoint(x: rect.minX, y: rect.minY + arm))
        corners.line(to: NSPoint(x: rect.minX, y: rect.minY))
        corners.line(to: NSPoint(x: rect.minX + arm, y: rect.minY))

        // Bottom-right
        corners.move(to: NSPoint(x: rect.maxX - arm, y: rect.minY))
        corners.line(to: NSPoint(x: rect.maxX, y: rect.minY))
        corners.line(to: NSPoint(x: rect.maxX, y: rect.minY + arm))
        corners.stroke()

        // Edge midpoint bars
        let edgeBar = min(22.0, min(rect.width, rect.height) * 0.25)
        let edges = NSBezierPath()
        edges.lineWidth = 3.0
        edges.lineCapStyle = .round

        edges.move(to: NSPoint(x: rect.midX - edgeBar / 2, y: rect.maxY))
        edges.line(to: NSPoint(x: rect.midX + edgeBar / 2, y: rect.maxY))
        edges.move(to: NSPoint(x: rect.midX - edgeBar / 2, y: rect.minY))
        edges.line(to: NSPoint(x: rect.midX + edgeBar / 2, y: rect.minY))

        edges.move(to: NSPoint(x: rect.minX, y: rect.midY - edgeBar / 2))
        edges.line(to: NSPoint(x: rect.minX, y: rect.midY + edgeBar / 2))
        edges.move(to: NSPoint(x: rect.maxX, y: rect.midY - edgeBar / 2))
        edges.line(to: NSPoint(x: rect.maxX, y: rect.midY + edgeBar / 2))
        edges.stroke()
    }

    private func drawDimensionBadge(for cropRect: CGRect) {
        let (pw, ph) = currentCropPixelSize()
        let text = "\(pw) × \(ph) px"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let textSize = str.size()
        let padH: CGFloat = 10
        let padV: CGFloat = 4
        let badgeW = textSize.width + padH * 2
        let badgeH = textSize.height + padV * 2

        var bx = cropRect.midX - badgeW / 2
        var by = cropRect.maxY + 8
        if by + badgeH > bounds.maxY - 6 {
            by = cropRect.maxY - badgeH - 8
        }
        bx = max(8, min(bounds.maxX - badgeW - 8, bx))

        let badgeRect = NSRect(x: bx, y: by, width: badgeW, height: badgeH)
        let bgPath = NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        bgPath.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        bgPath.lineWidth = 1
        bgPath.stroke()

        str.draw(at: NSPoint(x: badgeRect.minX + padH, y: badgeRect.minY + padV))
    }

    // MARK: - Mouse Hit Testing & Dragging

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func hitTestHandle(at pt: NSPoint) -> DragHandle {
        let r = currentCropViewRect()
        guard r.width > 0, r.height > 0 else { return .none }
        let tol = handleHitRadius

        func near(_ a: NSPoint, _ b: NSPoint) -> Bool {
            hypot(a.x - b.x, a.y - b.y) <= tol
        }

        if near(pt, NSPoint(x: r.minX, y: r.maxY)) { return .topLeft }
        if near(pt, NSPoint(x: r.maxX, y: r.maxY)) { return .topRight }
        if near(pt, NSPoint(x: r.minX, y: r.minY)) { return .bottomLeft }
        if near(pt, NSPoint(x: r.maxX, y: r.minY)) { return .bottomRight }

        if abs(pt.y - r.maxY) <= tol && pt.x >= r.minX - tol && pt.x <= r.maxX + tol { return .top }
        if abs(pt.y - r.minY) <= tol && pt.x >= r.minX - tol && pt.x <= r.maxX + tol { return .bottom }
        if abs(pt.x - r.minX) <= tol && pt.y >= r.minY - tol && pt.y <= r.maxY + tol { return .left }
        if abs(pt.x - r.maxX) <= tol && pt.y >= r.minY - tol && pt.y <= r.maxY + tol { return .right }

        if r.contains(pt) { return .move }
        return .none
    }

    private func cursor(for handle: DragHandle) -> NSCursor {
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .topRight, .bottomLeft, .bottomRight: return .crosshair
        case .move: return .openHand
        case .none: return .arrow
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        cursor(for: hitTestHandle(at: pt)).set()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        activeHandle = hitTestHandle(at: pt)
        dragStartPoint = pt
        dragStartCropRect = currentCropViewRect()
        if activeHandle == .move {
            NSCursor.closedHand.set()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard activeHandle != .none, imageRect.width > 0, imageRect.height > 0 else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let dx = pt.x - dragStartPoint.x
        let dy = pt.y - dragStartPoint.y
        let minSide = min(minCropPoints, min(imageRect.width, imageRect.height))
        let lockedRatio = selectedPreset.ratio(originalPixelSize: imagePixelSize)

        var r = dragStartCropRect

        if activeHandle == .move {
            r.origin.x = max(imageRect.minX, min(imageRect.maxX - r.width, r.origin.x + dx))
            r.origin.y = max(imageRect.minY, min(imageRect.maxY - r.height, r.origin.y + dy))
            setNormalizedCrop(fromViewRect: r)
            needsDisplay = true
            return
        }

        if let ratio = lockedRatio {
            r = resizedRectWithAspectRatio(start: dragStartCropRect, handle: activeHandle, dx: dx, dy: dy, ratio: ratio, minSide: minSide)
        } else {
            var minX = r.minX
            var maxX = r.maxX
            var minY = r.minY
            var maxY = r.maxY

            switch activeHandle {
            case .left, .topLeft, .bottomLeft:
                minX = max(imageRect.minX, min(maxX - minSide, minX + dx))
            case .right, .topRight, .bottomRight:
                maxX = min(imageRect.maxX, max(minX + minSide, maxX + dx))
            default:
                break
            }

            switch activeHandle {
            case .top, .topLeft, .topRight:
                maxY = min(imageRect.maxY, max(minY + minSide, maxY + dy))
            case .bottom, .bottomLeft, .bottomRight:
                minY = max(imageRect.minY, min(maxY - minSide, minY + dy))
            default:
                break
            }

            r = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        setNormalizedCrop(fromViewRect: r)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        activeHandle = .none
        let pt = convert(event.locationInWindow, from: nil)
        cursor(for: hitTestHandle(at: pt)).set()
    }

    private func resizedRectWithAspectRatio(
        start: CGRect,
        handle: DragHandle,
        dx: CGFloat,
        dy: CGFloat,
        ratio: CGFloat,
        minSide: CGFloat
    ) -> CGRect {
        let minW = max(minSide, minSide * ratio)
        let minH = minW / ratio

        switch handle {
        case .topRight:
            let anchor = CGPoint(x: start.minX, y: start.minY)
            let maxW = imageRect.maxX - anchor.x
            let maxH = imageRect.maxY - anchor.y
            var newW = max(minW, min(maxW, start.width + dx))
            var newH = newW / ratio
            if newH > maxH { newH = maxH; newW = newH * ratio }
            if newH < minH { newH = minH; newW = newH * ratio }
            return CGRect(x: anchor.x, y: anchor.y, width: newW, height: newH)

        case .bottomRight:
            let anchor = CGPoint(x: start.minX, y: start.maxY)
            let maxW = imageRect.maxX - anchor.x
            let maxH = anchor.y - imageRect.minY
            var newW = max(minW, min(maxW, start.width + dx))
            var newH = newW / ratio
            if newH > maxH { newH = maxH; newW = newH * ratio }
            if newH < minH { newH = minH; newW = newH * ratio }
            return CGRect(x: anchor.x, y: anchor.y - newH, width: newW, height: newH)

        case .topLeft:
            let anchor = CGPoint(x: start.maxX, y: start.minY)
            let maxW = anchor.x - imageRect.minX
            let maxH = imageRect.maxY - anchor.y
            var newW = max(minW, min(maxW, start.width - dx))
            var newH = newW / ratio
            if newH > maxH { newH = maxH; newW = newH * ratio }
            if newH < minH { newH = minH; newW = newH * ratio }
            return CGRect(x: anchor.x - newW, y: anchor.y, width: newW, height: newH)

        case .bottomLeft:
            let anchor = CGPoint(x: start.maxX, y: start.maxY)
            let maxW = anchor.x - imageRect.minX
            let maxH = anchor.y - imageRect.minY
            var newW = max(minW, min(maxW, start.width - dx))
            var newH = newW / ratio
            if newH > maxH { newH = maxH; newW = newH * ratio }
            if newH < minH { newH = minH; newW = newH * ratio }
            return CGRect(x: anchor.x - newW, y: anchor.y - newH, width: newW, height: newH)

        case .right:
            let maxW = imageRect.maxX - start.minX
            var newW = max(minW, min(maxW, start.width + dx))
            var newH = newW / ratio
            if newH > imageRect.height { newH = imageRect.height; newW = newH * ratio }
            let y = max(imageRect.minY, min(imageRect.maxY - newH, start.midY - newH / 2))
            return CGRect(x: start.minX, y: y, width: newW, height: newH)

        case .left:
            let maxW = start.maxX - imageRect.minX
            var newW = max(minW, min(maxW, start.width - dx))
            var newH = newW / ratio
            if newH > imageRect.height { newH = imageRect.height; newW = newH * ratio }
            let y = max(imageRect.minY, min(imageRect.maxY - newH, start.midY - newH / 2))
            return CGRect(x: start.maxX - newW, y: y, width: newW, height: newH)

        case .top:
            let maxH = imageRect.maxY - start.minY
            var newH = max(minH, min(maxH, start.height + dy))
            var newW = newH * ratio
            if newW > imageRect.width { newW = imageRect.width; newH = newW / ratio }
            let x = max(imageRect.minX, min(imageRect.maxX - newW, start.midX - newW / 2))
            return CGRect(x: x, y: start.minY, width: newW, height: newH)

        case .bottom:
            let maxH = start.maxY - imageRect.minY
            var newH = max(minH, min(maxH, start.height - dy))
            var newW = newH * ratio
            if newW > imageRect.width { newW = imageRect.width; newH = newW / ratio }
            let x = max(imageRect.minX, min(imageRect.maxX - newW, start.midX - newW / 2))
            return CGRect(x: x, y: start.maxY - newH, width: newW, height: newH)

        default:
            return start
        }
    }
}
