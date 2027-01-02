import AppKit

protocol ControlBarViewDelegate: AnyObject {
    func controlBarDidTapPrevious()
    func controlBarDidTapNext()
    func controlBarDidTapPrimaryPlay()
    func controlBarDidTapZoomIn()
    func controlBarDidTapZoomOut()
    func controlBarDidTapZoomToggle()
    func controlBarDidTapRotateLeft()
    func controlBarDidTapRotateRight()
    func controlBarDidTapFlipHorizontal()
    func controlBarDidTapCrop()
    func controlBarDidTapResize()
    func controlBarDidTapAdjust()
    func controlBarDidTapSaveTransform()
    func controlBarDidTapFilmstrip()
    func controlBarDidTapInfo()
    func controlBarDidTapRevealInFinder()
    func controlBarDidTapCopy()
    func controlBarDidTapFullscreen()
    func controlBarDidTapTrash()
}

class HoverIconButton: NSButton {
    var hoverTintColor: NSColor? = nil
    var activeAccent: Bool = false {
        didSet { updateAppearance() }
    }
    var isCircularPrimary: Bool = false {
        didSet { updateAppearance() }
    }

    private var isHovered: Bool = false
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = 7
        contentTintColor = NSColor(calibratedWhite: 0.90, alpha: 1.0)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func layout() {
        super.layout()
        if isCircularPrimary {
            layer?.cornerRadius = bounds.height / 2.0
        }
    }

    func updateAppearance() {
        if isCircularPrimary {
            if activeAccent {
                layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(isHovered ? 0.95 : 0.85).cgColor
                contentTintColor = .white
            } else {
                layer?.backgroundColor = NSColor(calibratedWhite: isHovered ? 0.34 : 0.25, alpha: 1.0).cgColor
                contentTintColor = .white
            }
            return
        }

        if activeAccent {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isHovered ? 0.38 : 0.28).cgColor
            contentTintColor = NSColor(calibratedRed: 0.45, green: 0.72, blue: 1.0, alpha: 1.0)
        } else if isHovered && isEnabled {
            if let hoverTint = hoverTintColor {
                layer?.backgroundColor = hoverTint.withAlphaComponent(0.22).cgColor
                contentTintColor = hoverTint
            } else {
                layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
                contentTintColor = .white
            }
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = isEnabled
                ? NSColor(calibratedWhite: 0.86, alpha: 1.0)
                : NSColor(calibratedWhite: 0.42, alpha: 1.0)
        }
    }

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }
}

final class ControlBarView: NSView {
    weak var delegate: ControlBarViewDelegate?

    private let backgroundView = NSVisualEffectView()
    private let topBorder = NSView()

    // Left buttons
    private let filmstripButton = HoverIconButton()
    private let infoButton = HoverIconButton()
    private let finderButton = HoverIconButton()
    private let copyButton = HoverIconButton()

    // Center classic Windows Photo Viewer cluster
    private let zoomOutButton = HoverIconButton()
    private let zoomLabelButton = HoverIconButton()
    private let zoomInButton = HoverIconButton()
    private let prevButton = HoverIconButton()
    private let playButton = HoverIconButton()
    private let nextButton = HoverIconButton()
    private let rotateLeftButton = HoverIconButton()
    private let rotateRightButton = HoverIconButton()
    private let flipHButton = HoverIconButton()
    private let cropButton = HoverIconButton()
    private let resizeButton = HoverIconButton()
    private let adjustButton = HoverIconButton()

    // Right buttons
    private let saveTransformButton = HoverIconButton()
    private let fullscreenButton = HoverIconButton()
    private let trashButton = HoverIconButton()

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

        // Configure buttons
        configureButton(filmstripButton, symbol: "film", tooltip: "Barra miniature (T)", action: #selector(tapFilmstrip))
        configureButton(infoButton, symbol: "info.circle", tooltip: "Mostra/Nascondi info (I)", action: #selector(tapInfo))
        configureButton(finderButton, symbol: "folder", tooltip: "Mostra nel Finder (⌘R)", action: #selector(tapFinder))
        configureButton(copyButton, symbol: "doc.on.doc", tooltip: "Copia immagine (⌘C)", action: #selector(tapCopy))

        configureButton(zoomOutButton, symbol: "minus.magnifyingglass", tooltip: "Zoom indietro (-)", action: #selector(tapZoomOut))
        configureZoomLabelButton()
        configureButton(zoomInButton, symbol: "plus.magnifyingglass", tooltip: "Zoom avanti (+)", action: #selector(tapZoomIn))

        configureButton(prevButton, symbol: "chevron.left", tooltip: "Immagine precedente (←)", action: #selector(tapPrev), size: 36, symbolPointSize: 15)
        configureButton(playButton, symbol: "play.fill", tooltip: "Avvia presentazione (S)", action: #selector(tapPlay), size: 40, symbolPointSize: 15)
        playButton.isCircularPrimary = true
        configureButton(nextButton, symbol: "chevron.right", tooltip: "Immagine successiva (→)", action: #selector(tapNext), size: 36, symbolPointSize: 15)

        configureButton(rotateLeftButton, symbol: "rotate.left", tooltip: "Ruota a sinistra (L)", action: #selector(tapRotateLeft))
        configureButton(rotateRightButton, symbol: "rotate.right", tooltip: "Ruota a destra (R)", action: #selector(tapRotateRight))
        configureButton(flipHButton, symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", tooltip: "Capovolgi orizzontalmente (H)", action: #selector(tapFlipH))
        configureButton(cropButton, symbol: "crop", tooltip: "Ritaglia immagine (C)", action: #selector(tapCrop))
        configureButton(resizeButton, symbol: "aspectratio", tooltip: "Ridimensiona immagine (E)", action: #selector(tapResize))
        configureButton(adjustButton, symbol: "slider.horizontal.3", tooltip: "Modifica foto e preset (A)", action: #selector(tapAdjust))

        configureButton(saveTransformButton, symbol: "square.and.arrow.down", tooltip: "Salva rotazione su disco (⌘S)", action: #selector(tapSaveTransform))
        saveTransformButton.hoverTintColor = .systemGreen
        saveTransformButton.isHidden = true

        configureButton(fullscreenButton, symbol: "arrow.up.left.and.arrow.down.right", tooltip: "Tutto schermo (F)", action: #selector(tapFullscreen))
        configureButton(trashButton, symbol: "trash", tooltip: "Sposta nel Cestino (⌫)", action: #selector(tapTrash))
        trashButton.hoverTintColor = .systemRed

        let leftStack = NSStackView(views: [filmstripButton, infoButton, makeDivider(), finderButton, copyButton])
        leftStack.orientation = .horizontal
        leftStack.spacing = 4
        leftStack.alignment = .centerY
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let centerStack = NSStackView(views: [
            zoomOutButton, zoomLabelButton, zoomInButton,
            makeDivider(),
            prevButton, playButton, nextButton,
            makeDivider(),
            rotateLeftButton, rotateRightButton, flipHButton,
            makeDivider(),
            cropButton, resizeButton, adjustButton
        ])
        centerStack.orientation = .horizontal
        centerStack.spacing = 5
        centerStack.alignment = .centerY
        centerStack.translatesAutoresizingMaskIntoConstraints = false

        let rightStack = NSStackView(views: [saveTransformButton, fullscreenButton, makeDivider(), trashButton])
        rightStack.orientation = .horizontal
        rightStack.spacing = 4
        rightStack.alignment = .centerY
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(centerStack)
        addSubview(rightStack)

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),

            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            centerStack.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            centerStack.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),
            centerStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -12),

            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    private func configureButton(
        _ button: HoverIconButton,
        symbol: String,
        tooltip: String,
        action: Selector,
        size: CGFloat = 32,
        symbolPointSize: CGFloat = 14
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .medium)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(config)
        button.toolTip = tooltip
        button.target = self
        button.action = action
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size)
        ])
        button.updateAppearance()
    }

    private func configureZoomLabelButton() {
        zoomLabelButton.translatesAutoresizingMaskIntoConstraints = false
        zoomLabelButton.imagePosition = .noImage
        zoomLabelButton.title = "Adatta"
        zoomLabelButton.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        zoomLabelButton.toolTip = "Alterna Adatta / Dimensioni reali (0 / 1)"
        zoomLabelButton.target = self
        zoomLabelButton.action = #selector(tapZoomToggle)
        NSLayoutConstraint.activate([
            zoomLabelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 50),
            zoomLabelButton.heightAnchor.constraint(equalToConstant: 28)
        ])
        zoomLabelButton.updateAppearance()
    }

    private func makeDivider() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.14).cgColor
        NSLayoutConstraint.activate([
            v.widthAnchor.constraint(equalToConstant: 1),
            v.heightAnchor.constraint(equalToConstant: 20)
        ])
        return v
    }

    // MARK: - State Updates

    func updateState(
        hasMedia: Bool,
        isVideo: Bool,
        canNavigate: Bool,
        zoomPercent: Int,
        isFit: Bool,
        isSlideshowRunning: Bool,
        isVideoPlaying: Bool,
        isFilmstripVisible: Bool,
        isInfoVisible: Bool,
        isFullscreen: Bool,
        hasUnsavedTransform: Bool,
        isCropping: Bool,
        isEditingAdjustments: Bool
    ) {
        filmstripButton.isEnabled = hasMedia
        filmstripButton.activeAccent = isFilmstripVisible && hasMedia

        infoButton.isEnabled = hasMedia
        infoButton.activeAccent = isInfoVisible && hasMedia

        finderButton.isEnabled = hasMedia
        copyButton.isEnabled = hasMedia && !isVideo

        zoomOutButton.isEnabled = hasMedia && !isVideo && !isCropping
        zoomInButton.isEnabled = hasMedia && !isVideo && !isCropping
        zoomLabelButton.isEnabled = hasMedia && !isVideo && !isCropping
        let zoomText = isVideo ? "Video" : (isFit ? "Adatta" : "\(zoomPercent)%")
        let textColor = (hasMedia && !isVideo)
            ? NSColor(calibratedWhite: 0.90, alpha: 1.0)
            : NSColor(calibratedWhite: 0.45, alpha: 1.0)
        zoomLabelButton.attributedTitle = NSAttributedString(
            string: zoomText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: textColor
            ]
        )

        prevButton.isEnabled = canNavigate
        nextButton.isEnabled = canNavigate

        playButton.isEnabled = hasMedia
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        if isSlideshowRunning {
            playButton.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: "Ferma presentazione")?.withSymbolConfiguration(config)
            playButton.toolTip = "Ferma presentazione (S)"
            playButton.activeAccent = true
        } else if isVideo {
            let sym = isVideoPlaying ? "pause.fill" : "play.fill"
            playButton.image = NSImage(systemSymbolName: sym, accessibilityDescription: "Riproduci/Pausa video")?.withSymbolConfiguration(config)
            playButton.toolTip = isVideoPlaying ? "Pausa video (Spazio)" : "Riproduci video (Spazio)"
            playButton.activeAccent = false
        } else {
            playButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Avvia presentazione")?.withSymbolConfiguration(config)
            playButton.toolTip = "Avvia presentazione (S)"
            playButton.activeAccent = false
        }

        rotateLeftButton.isEnabled = hasMedia && !isVideo && !isCropping
        rotateRightButton.isEnabled = hasMedia && !isVideo && !isCropping
        flipHButton.isEnabled = hasMedia && !isVideo && !isCropping
        cropButton.isEnabled = hasMedia && !isVideo
        cropButton.activeAccent = isCropping && hasMedia && !isVideo
        resizeButton.isEnabled = hasMedia && !isVideo && !isCropping
        adjustButton.isEnabled = hasMedia && !isVideo && !isCropping
        adjustButton.activeAccent = isEditingAdjustments && hasMedia && !isVideo

        saveTransformButton.isHidden = !(hasMedia && !isVideo && hasUnsavedTransform)
        saveTransformButton.isEnabled = hasMedia && !isVideo && hasUnsavedTransform

        let fsSymbol = isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        let fsConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        fullscreenButton.image = NSImage(systemSymbolName: fsSymbol, accessibilityDescription: "Tutto schermo")?.withSymbolConfiguration(fsConfig)
        fullscreenButton.toolTip = isFullscreen ? "Esci da tutto schermo (Esc / F)" : "Tutto schermo (F)"

        trashButton.isEnabled = hasMedia
    }

    // MARK: - Actions

    @objc private func tapFilmstrip() { delegate?.controlBarDidTapFilmstrip() }
    @objc private func tapInfo() { delegate?.controlBarDidTapInfo() }
    @objc private func tapFinder() { delegate?.controlBarDidTapRevealInFinder() }
    @objc private func tapCopy() { delegate?.controlBarDidTapCopy() }
    @objc private func tapZoomOut() { delegate?.controlBarDidTapZoomOut() }
    @objc private func tapZoomToggle() { delegate?.controlBarDidTapZoomToggle() }
    @objc private func tapZoomIn() { delegate?.controlBarDidTapZoomIn() }
    @objc private func tapPrev() { delegate?.controlBarDidTapPrevious() }
    @objc private func tapPlay() { delegate?.controlBarDidTapPrimaryPlay() }
    @objc private func tapNext() { delegate?.controlBarDidTapNext() }
    @objc private func tapRotateLeft() { delegate?.controlBarDidTapRotateLeft() }
    @objc private func tapRotateRight() { delegate?.controlBarDidTapRotateRight() }
    @objc private func tapFlipH() { delegate?.controlBarDidTapFlipHorizontal() }
    @objc private func tapCrop() { delegate?.controlBarDidTapCrop() }
    @objc private func tapResize() { delegate?.controlBarDidTapResize() }
    @objc private func tapAdjust() { delegate?.controlBarDidTapAdjust() }
    @objc private func tapSaveTransform() { delegate?.controlBarDidTapSaveTransform() }
    @objc private func tapFullscreen() { delegate?.controlBarDidTapFullscreen() }
    @objc private func tapTrash() { delegate?.controlBarDidTapTrash() }
}
