import AppKit

protocol FilmstripViewDelegate: AnyObject {
    func filmstripView(_ view: FilmstripView, didSelectIndex index: Int)
}

final class FilmstripView: NSView {
    weak var delegate: FilmstripViewDelegate?

    private let backgroundView = NSVisualEffectView()
    private let topBorder = NSView()
    private let scrollView = NSScrollView()
    private let stripDocumentView = FilmstripDocumentView()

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
        topBorder.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.10).cgColor
        addSubview(topBorder)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = stripDocumentView
        addSubview(scrollView)

        stripDocumentView.onSelectIndex = { [weak self] idx in
            guard let self = self else { return }
            self.delegate?.filmstripView(self, didSelectIndex: idx)
        }

        let topBorderHeight = topBorder.heightAnchor.constraint(equalToConstant: 1)
        topBorderHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorderHeight
        ])
    }

    func reload(items: [MediaItem], selectedIndex: Int) {
        stripDocumentView.update(items: items, selectedIndex: selectedIndex)
        scrollToIndex(selectedIndex, animated: false)
    }

    func updateSelection(_ index: Int, animated: Bool = true) {
        stripDocumentView.setSelectedIndex(index)
        scrollToIndex(index, animated: animated)
    }

    func scrollToIndex(_ index: Int, animated: Bool) {
        guard index >= 0 else { return }
        let cellRect = stripDocumentView.rectForItem(at: index)
        let visibleWidth = scrollView.contentView.bounds.width
        let docWidth = stripDocumentView.frame.width
        guard visibleWidth > 0, docWidth > visibleWidth else {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }

        let targetX = max(0, min(docWidth - visibleWidth, cellRect.midX - visibleWidth / 2.0))
        let targetPoint = NSPoint(x: targetX, y: 0)

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                scrollView.contentView.animator().setBoundsOrigin(targetPoint)
            }
            scrollView.reflectScrolledClipView(scrollView.contentView)
        } else {
            scrollView.contentView.scroll(to: targetPoint)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}

private final class FilmstripDocumentView: NSView {
    var onSelectIndex: ((Int) -> Void)?

    private var items: [MediaItem] = []
    private var selectedIndex: Int = -1
    private var thumbnails: [URL: NSImage] = [:]
    private var requestedURLs: Set<URL> = []

    private let itemWidth: CGFloat = 68
    private let itemHeight: CGFloat = 60
    private let spacing: CGFloat = 8
    private let horizontalPadding: CGFloat = 14
    private let stripHeight: CGFloat = 82

    override var isFlipped: Bool { true }

    func update(items: [MediaItem], selectedIndex: Int) {
        self.items = items
        self.selectedIndex = selectedIndex

        // Keep thumbnails only for current items to bound memory
        let currentSet = Set(items.map { $0.url })
        thumbnails = thumbnails.filter { currentSet.contains($0.key) }
        requestedURLs = requestedURLs.intersection(currentSet)

        let totalWidth = max(
            horizontalPadding * 2 + CGFloat(items.count) * (itemWidth + spacing) - (items.isEmpty ? 0 : spacing),
            100
        )
        frame = NSRect(x: 0, y: 0, width: totalWidth, height: stripHeight)
        needsDisplay = true
    }

    func setSelectedIndex(_ index: Int) {
        let old = selectedIndex
        selectedIndex = index
        if old >= 0 && old < items.count {
            setNeedsDisplay(rectForItem(at: old).insetBy(dx: -4, dy: -4))
        }
        if index >= 0 && index < items.count {
            setNeedsDisplay(rectForItem(at: index).insetBy(dx: -4, dy: -4))
        }
    }

    func rectForItem(at index: Int) -> NSRect {
        let x = horizontalPadding + CGFloat(index) * (itemWidth + spacing)
        let y = (stripHeight - itemHeight) / 2.0
        return NSRect(x: x, y: y, width: itemWidth, height: itemHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !items.isEmpty else { return }

        let stride = itemWidth + spacing
        let firstIdx = max(0, Int(floor((dirtyRect.minX - horizontalPadding) / stride)))
        let lastIdx = min(items.count - 1, Int(ceil((dirtyRect.maxX - horizontalPadding) / stride)))
        guard firstIdx <= lastIdx else { return }

        for idx in firstIdx...lastIdx {
            let item = items[idx]
            let cellRect = rectForItem(at: idx)
            let isSelected = (idx == selectedIndex)

            let rounded = NSBezierPath(roundedRect: cellRect, xRadius: 6, yRadius: 6)

            // Placeholder dark tile
            NSColor(calibratedWhite: 0.16, alpha: 1.0).setFill()
            rounded.fill()

            if let thumb = thumbnails[item.url] {
                NSGraphicsContext.saveGraphicsState()
                rounded.addClip()
                let drawRect = aspectFillRect(for: thumb.size, inside: cellRect)
                thumb.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: isSelected ? 1.0 : 0.78, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
                NSGraphicsContext.restoreGraphicsState()
            } else {
                requestThumbnailIfNeeded(for: item, index: idx)
            }

            // Video indicator pill
            if item.kind == .video {
                let badgeSize: CGFloat = 20
                let badgeRect = NSRect(
                    x: cellRect.midX - badgeSize / 2,
                    y: cellRect.midY - badgeSize / 2,
                    width: badgeSize,
                    height: badgeSize
                )
                NSColor.black.withAlphaComponent(0.6).setFill()
                NSBezierPath(ovalIn: badgeRect).fill()

                let iconConfig = NSImage.SymbolConfiguration(paletteColors: [.white])
                if let playIcon = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)?.withSymbolConfiguration(iconConfig) {
                    let iconRect = badgeRect.insetBy(dx: 5, dy: 5)
                    playIcon.draw(in: iconRect)
                }
            }

            // Selection ring or subtle outline
            if isSelected {
                NSColor.controlAccentColor.setStroke()
                rounded.lineWidth = 2.5
                rounded.stroke()
            } else {
                NSColor(calibratedWhite: 1.0, alpha: 0.12).setStroke()
                rounded.lineWidth = 1.0
                rounded.stroke()
            }
        }
    }

    private func requestThumbnailIfNeeded(for item: MediaItem, index: Int) {
        let url = item.url
        guard !requestedURLs.contains(url) else { return }
        requestedURLs.insert(url)

        ImageCache.shared.loadThumbnail(for: item, maxPixelSize: 160) { [weak self] image in
            guard let self = self else { return }
            if let image = image {
                self.thumbnails[url] = image
                if let currentIdx = self.items.firstIndex(where: { $0.url == url }) {
                    self.setNeedsDisplay(self.rectForItem(at: currentIdx).insetBy(dx: -2, dy: -2))
                }
            }
        }
    }

    private func aspectFillRect(for imageSize: NSSize, inside target: NSRect) -> NSRect {
        guard imageSize.width > 0 && imageSize.height > 0 else { return target }
        let scale = max(target.width / imageSize.width, target.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return NSRect(x: target.midX - w / 2.0, y: target.midY - h / 2.0, width: w, height: h)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let stride = itemWidth + spacing
        let idx = Int(floor((pt.x - horizontalPadding) / stride))
        if idx >= 0 && idx < items.count && rectForItem(at: idx).contains(pt) {
            onSelectIndex?(idx)
        }
    }
}
