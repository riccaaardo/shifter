import AppKit

final class InfoOverlayView: NSView {
    private let pillView = NSVisualEffectView()
    private let mainStack = NSStackView()
    private let primaryLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")

    var showExtendedDetails: Bool = false {
        didSet {
            detailLabel.isHidden = !showExtendedDetails || detailLabel.stringValue.isEmpty
        }
    }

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

        pillView.translatesAutoresizingMaskIntoConstraints = false
        pillView.material = .hudWindow
        pillView.blendingMode = .withinWindow
        pillView.state = .active
        pillView.appearance = NSAppearance(named: .darkAqua)
        pillView.wantsLayer = true
        pillView.layer?.cornerRadius = 10
        pillView.layer?.borderWidth = 1
        pillView.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
        addSubview(pillView)

        primaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        primaryLabel.textColor = NSColor(calibratedWhite: 0.94, alpha: 1.0)
        primaryLabel.lineBreakMode = .byTruncatingMiddle
        primaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        detailLabel.textColor = NSColor(calibratedWhite: 0.72, alpha: 1.0)
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.isHidden = true

        mainStack.orientation = .vertical
        mainStack.alignment = .centerX
        mainStack.spacing = 2
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(primaryLabel)
        mainStack.addArrangedSubview(detailLabel)
        pillView.addSubview(mainStack)

        NSLayoutConstraint.activate([
            pillView.leadingAnchor.constraint(equalTo: leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: trailingAnchor),
            pillView.topAnchor.constraint(equalTo: topAnchor),
            pillView.bottomAnchor.constraint(equalTo: bottomAnchor),

            mainStack.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -14),
            mainStack.topAnchor.constraint(equalTo: pillView.topAnchor, constant: 7),
            mainStack.bottomAnchor.constraint(equalTo: pillView.bottomAnchor, constant: -7)
        ])
    }

    func update(
        item: MediaItem?,
        index: Int,
        total: Int,
        metadata: MediaMetadata?,
        zoomPercent: Int,
        isFit: Bool,
        isSlideshow: Bool
    ) {
        guard let item = item else {
            isHidden = true
            return
        }

        var parts: [String] = []
        if total > 0 {
            parts.append("\(index + 1) / \(total)")
        }
        parts.append(item.fileName)

        if let meta = metadata {
            if !meta.formattedDimensions.isEmpty {
                parts.append(meta.formattedDimensions)
            }
            if !meta.formattedFileSize.isEmpty {
                parts.append(meta.formattedFileSize)
            }
            if let duration = meta.formattedDuration {
                parts.append("▶ \(duration)")
            } else if meta.frameCount > 1 {
                parts.append("GIF (\(meta.frameCount)f)")
            }
        }

        if item.kind == .image {
            parts.append(isFit ? "Adatta" : "\(zoomPercent)%")
        }

        if isSlideshow {
            parts.append("Presentazione")
        }

        primaryLabel.stringValue = parts.joined(separator: "  ·  ")

        var extraParts: [String] = []
        if let meta = metadata {
            if !meta.formatLabel.isEmpty {
                extraParts.append(meta.formatLabel)
            }
            if let cam = meta.cameraInfo, !cam.isEmpty {
                extraParts.append(cam)
            }
            if let date = meta.dateTaken, !date.isEmpty {
                extraParts.append(date)
            }
        }
        extraParts.append(item.url.deletingLastPathComponent().path)
        detailLabel.stringValue = extraParts.joined(separator: "  ·  ")
        detailLabel.isHidden = !showExtendedDetails || detailLabel.stringValue.isEmpty
    }
}

final class ToastView: NSView {
    private let bg = NSVisualEffectView()
    private let label = NSTextField(labelWithString: "")
    private var hideWorkItem: DispatchWorkItem?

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
        alphaValue = 0
        isHidden = true

        bg.translatesAutoresizingMaskIntoConstraints = false
        bg.material = .hudWindow
        bg.blendingMode = .withinWindow
        bg.state = .active
        bg.appearance = NSAppearance(named: .darkAqua)
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 10
        bg.layer?.borderWidth = 1
        bg.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.16).cgColor
        addSubview(bg)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        bg.addSubview(label)

        NSLayoutConstraint.activate([
            bg.leadingAnchor.constraint(equalTo: leadingAnchor),
            bg.trailingAnchor.constraint(equalTo: trailingAnchor),
            bg.topAnchor.constraint(equalTo: topAnchor),
            bg.bottomAnchor.constraint(equalTo: bottomAnchor),

            label.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: bg.topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -8)
        ])
    }

    func show(_ message: String, duration: TimeInterval = 2.6) {
        hideWorkItem?.cancel()
        label.stringValue = message
        isHidden = false

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            self.animator().alphaValue = 1.0
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self.animator().alphaValue = 0.0
            }, completionHandler: {
                self.isHidden = true
            })
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
