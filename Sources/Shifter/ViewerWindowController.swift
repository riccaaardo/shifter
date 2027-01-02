import AppKit
import UniformTypeIdentifiers

enum InfoOverlayMode {
    case compact
    case extended
    case hidden

    var next: InfoOverlayMode {
        switch self {
        case .compact: return .extended
        case .extended: return .hidden
        case .hidden: return .compact
        }
    }
}

final class ViewerWindow: NSWindow {
    var onKeyDown: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Intercept Command+Backspace for Trash cleanly
        if event.modifierFlags.contains(.command) && (event.keyCode == 51 || event.keyCode == 117) {
            if onKeyDown?(event) == true {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class EmptyDropView: NSView {
    var onOpenClicked: (() -> Void)?
    var onDropURLs: (([URL]) -> Void)?

    private let stack = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Shifter")
    private let subtitleLabel = NSTextField(labelWithString: "Trascina qui un'immagine, un video o una cartella")
    private let openButton = NSButton(title: "Apri immagine o cartella…", target: nil, action: nil)
    private let hintsLabel = NSTextField(labelWithString: "← → Sfoglia   ·   F / Doppio click Tutto schermo   ·   T Miniature   ·   ⌫ Cestino")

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
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor

        let config = NSImage.SymbolConfiguration(pointSize: 54, weight: .light)
        iconView.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: "Shifter")?.withSymbolConfiguration(config)
        iconView.contentTintColor = NSColor(calibratedWhite: 0.55, alpha: 1.0)

        titleLabel.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        titleLabel.textColor = NSColor(calibratedWhite: 0.94, alpha: 1.0)

        subtitleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedWhite: 0.62, alpha: 1.0)

        openButton.bezelStyle = .rounded
        openButton.controlSize = .large
        openButton.keyEquivalent = ""
        openButton.target = self
        openButton.action = #selector(openTapped)

        hintsLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        hintsLabel.textColor = NSColor(calibratedWhite: 0.45, alpha: 1.0)

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(subtitleLabel)
        stack.setCustomSpacing(20, after: subtitleLabel)
        stack.addArrangedSubview(openButton)
        stack.setCustomSpacing(28, after: openButton)
        stack.addArrangedSubview(hintsLabel)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        registerForDraggedTypes([.fileURL])
    }

    @objc private func openTapped() {
        onOpenClicked?()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        return sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        onDropURLs?(urls)
        return true
    }
}

final class ViewerWindowController: NSWindowController, NSWindowDelegate,
                                    FolderLibraryDelegate,
                                    ImageCanvasViewDelegate,
                                    VideoCanvasViewDelegate,
                                    ControlBarViewDelegate,
                                    FilmstripViewDelegate,
                                    CropOverlayViewDelegate,
                                    CropToolbarViewDelegate,
                                    EditSidebarViewDelegate {

    let library = FolderLibrary()

    private let rootView = NSView()
    private let stageContainer = NSView()
    private let imageCanvas = ImageCanvasView()
    private let videoCanvas = VideoCanvasView()
    private let emptyView = EmptyDropView()
    private let loadingIndicator = NSProgressIndicator()
    private let infoOverlay = InfoOverlayView()
    private let cropOverlay = CropOverlayView()
    private let toastView = ToastView()
    private let filmstripView = FilmstripView()
    private let controlBar = ControlBarView()
    private let cropToolbar = CropToolbarView()
    private let editSidebar = EditSidebarView()

    private var filmstripHeightConstraint: NSLayoutConstraint!
    private var controlBarHeightConstraint: NSLayoutConstraint!
    private var editSidebarWidthConstraint: NSLayoutConstraint!

    private var isFilmstripVisible: Bool = false
    private var isChromeHidden: Bool = false
    private var infoMode: InfoOverlayMode = .compact
    private var isFullscreen: Bool = false
    private var isCropping: Bool = false
    private var isEditSidebarVisible: Bool = false
    private var activeResizeSheet: ResizeSheetController?
    private var activeBatchSheet: BatchApplySheetController?

    private var currentAdjustments = PhotoAdjustments()
    private var lastRenderedPreviewCG: CGImage?
    private var editPreviewGeneration: Int = 0
    private var currentRedEyeRadius: Double = 0.025

    private var currentMetadata: MediaMetadata?
    private var currentZoomPercent: Int = 100
    private var currentIsFit: Bool = true
    private var isVideoPlaying: Bool = false

    // Per-session transforms remembered by URL
    private var transformsByURL: [URL: ImageTransform] = [:]

    // Loading race guard
    private var loadGeneration: Int = 0
    private var spinnerWorkItem: DispatchWorkItem?

    // Slideshow state
    private(set) var isSlideshowRunning: Bool = false
    var slideshowInterval: TimeInterval = 3.0 {
        didSet {
            if isSlideshowRunning {
                scheduleSlideshowTick()
            }
        }
    }
    private var slideshowTimer: Timer?

    init() {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(1280, max(820, (screenFrame.width * 0.82).rounded()))
        let height = min(840, max(560, (screenFrame.height * 0.82).rounded()))
        let originX = screenFrame.midX - width / 2.0
        let originY = screenFrame.midY - height / 2.0
        let rect = NSRect(x: originX, y: originY, width: width, height: height)

        let window = ViewerWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Shifter"
        window.minSize = NSSize(width: 820, height: 500)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        window.titlebarAppearsTransparent = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false

        super.init(window: window)

        window.delegate = self
        window.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }

        library.delegate = self
        setupUI()
        updateUIState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let window = window else { return }

        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor
        window.contentView = rootView

        stageContainer.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.wantsLayer = true
        rootView.addSubview(stageContainer)

        imageCanvas.translatesAutoresizingMaskIntoConstraints = false
        imageCanvas.delegate = self
        stageContainer.addSubview(imageCanvas)

        videoCanvas.translatesAutoresizingMaskIntoConstraints = false
        videoCanvas.delegate = self
        videoCanvas.isHidden = true
        stageContainer.addSubview(videoCanvas)

        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.onOpenClicked = { [weak self] in self?.promptOpenFiles() }
        emptyView.onDropURLs = { [weak self] urls in self?.open(urls: urls) }
        stageContainer.addSubview(emptyView)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .regular
        loadingIndicator.isDisplayedWhenStopped = false
        loadingIndicator.appearance = NSAppearance(named: .darkAqua)
        stageContainer.addSubview(loadingIndicator)

        infoOverlay.translatesAutoresizingMaskIntoConstraints = false
        infoOverlay.isHidden = true
        stageContainer.addSubview(infoOverlay)

        cropOverlay.translatesAutoresizingMaskIntoConstraints = false
        cropOverlay.delegate = self
        cropOverlay.isHidden = true
        stageContainer.addSubview(cropOverlay)

        toastView.translatesAutoresizingMaskIntoConstraints = false
        stageContainer.addSubview(toastView)

        filmstripView.translatesAutoresizingMaskIntoConstraints = false
        filmstripView.delegate = self
        filmstripView.isHidden = true
        rootView.addSubview(filmstripView)

        controlBar.translatesAutoresizingMaskIntoConstraints = false
        controlBar.delegate = self
        rootView.addSubview(controlBar)

        cropToolbar.translatesAutoresizingMaskIntoConstraints = false
        cropToolbar.delegate = self
        cropToolbar.isHidden = true
        rootView.addSubview(cropToolbar)

        editSidebar.translatesAutoresizingMaskIntoConstraints = false
        editSidebar.delegate = self
        editSidebar.isHidden = true
        rootView.addSubview(editSidebar)

        filmstripHeightConstraint = filmstripView.heightAnchor.constraint(equalToConstant: 0)
        controlBarHeightConstraint = controlBar.heightAnchor.constraint(equalToConstant: 56)
        editSidebarWidthConstraint = editSidebar.widthAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            controlBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            controlBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            controlBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            controlBarHeightConstraint,

            cropToolbar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            cropToolbar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            cropToolbar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            cropToolbar.heightAnchor.constraint(equalTo: controlBar.heightAnchor),

            editSidebar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            editSidebar.topAnchor.constraint(equalTo: rootView.topAnchor),
            editSidebar.bottomAnchor.constraint(equalTo: controlBar.topAnchor),
            editSidebarWidthConstraint,

            filmstripView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            filmstripView.trailingAnchor.constraint(equalTo: editSidebar.leadingAnchor),
            filmstripView.bottomAnchor.constraint(equalTo: controlBar.topAnchor),
            filmstripHeightConstraint,

            stageContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            stageContainer.trailingAnchor.constraint(equalTo: editSidebar.leadingAnchor),
            stageContainer.topAnchor.constraint(equalTo: rootView.topAnchor),
            stageContainer.bottomAnchor.constraint(equalTo: filmstripView.topAnchor),

            imageCanvas.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            imageCanvas.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            imageCanvas.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            imageCanvas.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            videoCanvas.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            videoCanvas.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            videoCanvas.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            videoCanvas.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            emptyView.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            emptyView.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            emptyView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            loadingIndicator.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: stageContainer.centerYAnchor),

            infoOverlay.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            infoOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor, constant: 12),
            infoOverlay.leadingAnchor.constraint(greaterThanOrEqualTo: stageContainer.leadingAnchor, constant: 16),
            infoOverlay.trailingAnchor.constraint(lessThanOrEqualTo: stageContainer.trailingAnchor, constant: -16),

            cropOverlay.leadingAnchor.constraint(equalTo: stageContainer.leadingAnchor),
            cropOverlay.trailingAnchor.constraint(equalTo: stageContainer.trailingAnchor),
            cropOverlay.topAnchor.constraint(equalTo: stageContainer.topAnchor),
            cropOverlay.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor),

            toastView.centerXAnchor.constraint(equalTo: stageContainer.centerXAnchor),
            toastView.bottomAnchor.constraint(equalTo: stageContainer.bottomAnchor, constant: -18)
        ])
    }

    // MARK: - Opening Files

    func open(urls: [URL]) {
        exitCropMode()
        stopSlideshow(silent: true)
        library.open(urls: urls)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func promptOpenFiles() {
        let panel = NSOpenPanel()
        panel.title = "Apri immagini, video o cartella"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            .image, .movie, .mpeg4Movie, .quickTimeMovie, .folder
        ]

        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .OK && !panel.urls.isEmpty {
                self?.open(urls: panel.urls)
            }
        }

        if let window = window {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }

    // MARK: - Displaying Current Media

    private func displayCurrentItem(crossfade: Bool = false) {
        loadGeneration += 1
        let gen = loadGeneration
        spinnerWorkItem?.cancel()
        loadingIndicator.stopAnimation(nil)
        resetActiveAdjustmentsForNewImage()

        guard let item = library.currentItem else {
            videoCanvas.stopAndClear()
            imageCanvas.clear()
            videoCanvas.isHidden = true
            imageCanvas.isHidden = true
            emptyView.isHidden = false
            currentMetadata = nil
            window?.title = "Shifter"
            stopSlideshow(silent: true)
            updateUIState()
            return
        }

        emptyView.isHidden = true
        updateWindowTitle(for: item)

        if item.kind == .video {
            if isEditSidebarVisible { closeEditSidebar() }
            imageCanvas.clear()
            imageCanvas.isHidden = true
            videoCanvas.isHidden = false
            currentMetadata = nil
            videoCanvas.load(url: item.url, loop: !isSlideshowRunning)
            isVideoPlaying = true
            updateUIState()

            ImageCache.shared.loadVideoMetadata(for: item) { [weak self] meta in
                guard let self = self, self.loadGeneration == gen else { return }
                self.currentMetadata = meta
                self.updateInfoOverlay()
            }
            prefetchNeighbors()
            return
        }

        // Image item
        videoCanvas.stopAndClear()
        videoCanvas.isHidden = true
        imageCanvas.isHidden = false

        let transform = transformsByURL[item.url] ?? ImageTransform()

        // Fast synchronous path if already cached (zero flicker!)
        if let cached = ImageCache.shared.cachedImage(for: item.url) {
            currentMetadata = cached.metadata
            imageCanvas.display(cached, transform: transform, crossfade: crossfade)
            updateUIState()
            prefetchNeighbors()
            return
        }

        // Delayed spinner if decode takes > 80ms
        currentMetadata = nil
        updateUIState()
        let spinnerWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.loadGeneration == gen else { return }
            self.loadingIndicator.startAnimation(nil)
        }
        spinnerWorkItem = spinnerWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: spinnerWork)

        ImageCache.shared.loadImage(for: item) { [weak self] decoded in
            guard let self = self, self.loadGeneration == gen else { return }
            self.spinnerWorkItem?.cancel()
            self.loadingIndicator.stopAnimation(nil)

            if let decoded = decoded {
                self.currentMetadata = decoded.metadata
                self.imageCanvas.display(decoded, transform: transform, crossfade: crossfade)
            } else {
                self.currentMetadata = nil
                self.imageCanvas.clear()
                self.toastView.show("Impossibile aprire \(item.fileName)")
            }
            self.updateUIState()
            self.prefetchNeighbors()
        }
    }

    private func prefetchNeighbors() {
        let neighbors = library.neighbors(ahead: 2, behind: 1)
        ImageCache.shared.prefetch(items: neighbors)
    }

    private func updateWindowTitle(for item: MediaItem) {
        let idx = library.currentIndex + 1
        let total = library.count
        window?.title = "\(item.fileName)  (\(idx) di \(total)) — Shifter"
    }

    private func updateUIState() {
        let item = library.currentItem
        let hasMedia = item != nil
        let isVideo = item?.kind == .video
        let hasUnsaved = item.map { !(transformsByURL[$0.url]?.isIdentity ?? true) } ?? false

        controlBar.updateState(
            hasMedia: hasMedia,
            isVideo: isVideo,
            canNavigate: library.count > 1,
            zoomPercent: currentZoomPercent,
            isFit: currentIsFit,
            isSlideshowRunning: isSlideshowRunning,
            isVideoPlaying: isVideoPlaying,
            isFilmstripVisible: isFilmstripVisible,
            isInfoVisible: infoMode != .hidden,
            isFullscreen: isFullscreen,
            hasUnsavedTransform: hasUnsaved,
            isCropping: isCropping,
            isEditingAdjustments: isEditSidebarVisible
        )

        updateInfoOverlay()
    }

    private func updateInfoOverlay() {
        guard let item = library.currentItem, !isChromeHidden, !isCropping, infoMode != .hidden else {
            infoOverlay.isHidden = true
            return
        }
        infoOverlay.isHidden = false
        infoOverlay.showExtendedDetails = (infoMode == .extended)
        infoOverlay.update(
            item: item,
            index: library.currentIndex,
            total: library.count,
            metadata: currentMetadata,
            zoomPercent: currentZoomPercent,
            isFit: currentIsFit,
            isSlideshow: isSlideshowRunning
        )
    }

    // MARK: - FolderLibraryDelegate

    func folderLibraryDidUpdate(_ library: FolderLibrary, reason: FolderUpdateReason) {
        switch reason {
        case .opened:
            filmstripView.reload(items: library.items, selectedIndex: library.currentIndex)
            displayCurrentItem(crossfade: false)

        case .navigated:
            filmstripView.updateSelection(library.currentIndex, animated: true)
            displayCurrentItem(crossfade: isSlideshowRunning)

        case .trashed(let entry):
            ImageCache.shared.invalidate(url: entry.originalURL)
            transformsByURL.removeValue(forKey: entry.originalURL)
            filmstripView.reload(items: library.items, selectedIndex: library.currentIndex)
            displayCurrentItem(crossfade: false)
            toastView.show("Spostato nel Cestino — ⌘Z per annullare", duration: 3.2)

        case .restored(let item):
            filmstripView.reload(items: library.items, selectedIndex: library.currentIndex)
            displayCurrentItem(crossfade: false)
            toastView.show("Ripristinato: \(item.fileName)")

        case .externalChange:
            filmstripView.reload(items: library.items, selectedIndex: library.currentIndex)
            displayCurrentItem(crossfade: false)
        }
    }

    // MARK: - Navigation & Actions

    @objc func navigateNext() {
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }
        library.goNext(wrap: true)
    }

    @objc func navigatePrevious() {
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }
        library.goPrevious(wrap: true)
    }

    @objc func navigateFirst() {
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }
        library.goFirst()
    }

    @objc func navigateLast() {
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }
        library.goLast()
    }

    @objc func zoomIn() {
        guard library.currentItem?.kind == .image else { return }
        imageCanvas.zoomIn()
    }

    @objc func zoomOut() {
        guard library.currentItem?.kind == .image else { return }
        imageCanvas.zoomOut()
    }

    @objc func zoomToFit() {
        guard library.currentItem?.kind == .image else { return }
        imageCanvas.zoomToFit()
    }

    @objc func zoomActualSize() {
        guard library.currentItem?.kind == .image else { return }
        imageCanvas.zoomActualSize()
    }

    @objc func rotateRight() {
        guard let item = library.currentItem, item.kind == .image else { return }
        var t = transformsByURL[item.url] ?? ImageTransform()
        t.rotateRight()
        transformsByURL[item.url] = t
        imageCanvas.applyTransform(t, animated: true)
        updateUIState()
    }

    @objc func rotateLeft() {
        guard let item = library.currentItem, item.kind == .image else { return }
        var t = transformsByURL[item.url] ?? ImageTransform()
        t.rotateLeft()
        transformsByURL[item.url] = t
        imageCanvas.applyTransform(t, animated: true)
        updateUIState()
    }

    @objc func flipHorizontal() {
        guard let item = library.currentItem, item.kind == .image else { return }
        var t = transformsByURL[item.url] ?? ImageTransform()
        t.toggleFlipHorizontal()
        transformsByURL[item.url] = t
        imageCanvas.applyTransform(t, animated: true)
        updateUIState()
    }

    @objc func flipVertical() {
        guard let item = library.currentItem, item.kind == .image else { return }
        var t = transformsByURL[item.url] ?? ImageTransform()
        t.toggleFlipVertical()
        transformsByURL[item.url] = t
        imageCanvas.applyTransform(t, animated: true)
        updateUIState()
    }

    @objc func resetTransform() {
        guard let item = library.currentItem, item.kind == .image else { return }
        transformsByURL.removeValue(forKey: item.url)
        imageCanvas.applyTransform(ImageTransform(), animated: true)
        updateUIState()
    }

    @objc func saveCurrentTransform() {
        guard let item = library.currentItem, item.kind == .image,
              let transform = transformsByURL[item.url], !transform.isIdentity,
              let cgImage = imageCanvas.currentCGImage else {
            return
        }

        do {
            try ImageCache.shared.saveTransformedImage(cgImage: cgImage, transform: transform, to: item.url)
            transformsByURL.removeValue(forKey: item.url)
            toastView.show("Rotazione salvata su disco")
            displayCurrentItem(crossfade: false)
        } catch {
            toastView.show("Impossibile salvare: \(error.localizedDescription)")
        }
    }

    // MARK: - Crop & Resize

    @objc func toggleCropMode() {
        if isCropping {
            exitCropMode()
            return
        }
        guard let item = library.currentItem, item.kind == .image,
              imageCanvas.currentCGImage != nil else {
            return
        }
        if isSlideshowRunning { stopSlideshow(silent: true) }
        if isEditSidebarVisible { closeEditSidebar() }

        // Ensure bottom bar is visible during crop mode even if chrome was hidden (Tab)
        if isChromeHidden {
            controlBarHeightConstraint.constant = 56
        }

        let canOverwrite = ImageCache.shared.canOverwrite(url: item.url)
        isCropping = true
        controlBar.isHidden = true
        cropToolbar.configure(canOverwrite: canOverwrite)
        cropToolbar.isHidden = false

        // Give breathing margin around the image so top/bottom/side handles never hit window or bar edges
        imageCanvas.fitPadding = 22
        imageCanvas.zoomToFit(animated: false)
        rootView.layoutSubtreeIfNeeded()

        cropOverlay.isHidden = false
        cropOverlay.beginCropping(
            imageRect: imageCanvas.displayedImageRect,
            pixelSize: imageCanvas.orientedImagePixelSize,
            canOverwrite: canOverwrite
        )
        updateUIState()
    }

    private func exitCropMode() {
        guard isCropping else { return }
        isCropping = false
        cropOverlay.isHidden = true
        cropToolbar.isHidden = true
        controlBar.isHidden = isChromeHidden
        if isChromeHidden {
            controlBarHeightConstraint.constant = 0
        }
        imageCanvas.fitPadding = 0
        imageCanvas.zoomToFit(animated: false)
        rootView.layoutSubtreeIfNeeded()
        updateUIState()
    }

    @objc func openResizeSheet() {
        exitCropMode()
        guard let window = window,
              let item = library.currentItem, item.kind == .image,
              let cgImage = imageCanvas.currentCGImage else {
            return
        }
        if isSlideshowRunning { stopSlideshow(silent: true) }

        let size = imageCanvas.orientedImagePixelSize
        let currentW = max(1, Int(size.width.rounded()))
        let currentH = max(1, Int(size.height.rounded()))
        let transform = transformsByURL[item.url] ?? ImageTransform()

        let sheet = ResizeSheetController(
            fileName: item.fileName,
            currentWidth: currentW,
            currentHeight: currentH,
            canOverwrite: ImageCache.shared.canOverwrite(url: item.url)
        )
        activeResizeSheet = sheet

        sheet.present(over: window) { [weak self] result in
            guard let self = self else { return }
            self.activeResizeSheet = nil
            guard let result = result else { return }

            guard let resized = ImageCache.shared.resizeImage(
                cgImage,
                transform: transform,
                targetWidth: result.targetWidth,
                targetHeight: result.targetHeight
            ) else {
                self.toastView.show("Errore durante il ridimensionamento")
                return
            }

            self.saveEditedImage(
                resized,
                sourceItem: item,
                mode: result.mode,
                copySuffix: "resized",
                overwriteToast: "Ridimensionata a \(result.targetWidth) × \(result.targetHeight) px"
            )
        }
    }

    private func saveEditedImage(
        _ edited: CGImage,
        sourceItem: MediaItem,
        mode: CropSaveMode,
        copySuffix: String,
        overwriteToast: String
    ) {
        library.suppressWatcherBriefly(seconds: 0.8)

        switch mode {
        case .overwrite:
            do {
                try ImageCache.shared.saveCGImage(edited, to: sourceItem.url)
                transformsByURL.removeValue(forKey: sourceItem.url)
                displayCurrentItem(crossfade: false)
                toastView.show(overwriteToast)
            } catch {
                toastView.show("Impossibile salvare: \(error.localizedDescription)")
            }

        case .saveCopy:
            let destURL = ImageCache.shared.uniqueCopyURL(for: sourceItem.url, suffix: copySuffix)
            do {
                try ImageCache.shared.saveCGImage(edited, to: destURL)
                library.refreshFromDisk(selecting: destURL)
                toastView.show("Copia salvata: \(destURL.lastPathComponent)")
            } catch {
                toastView.show("Impossibile salvare la copia: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - CropOverlayViewDelegate & CropToolbarViewDelegate

    func cropToolbar(_ view: CropToolbarView, didSelectPreset preset: CropAspectPreset) {
        cropOverlay.applyPreset(preset)
    }

    func cropToolbarDidTapCancel() {
        exitCropMode()
    }

    func cropToolbarDidTapOverwrite() {
        cropOverlay.triggerConfirm(mode: .overwrite)
    }

    func cropToolbarDidTapSaveCopy() {
        cropOverlay.triggerConfirm(mode: .saveCopy)
    }

    func cropOverlayDidCancel(_ view: CropOverlayView) {
        exitCropMode()
    }

    func cropOverlay(_ view: CropOverlayView, didConfirmNormalizedRect rect: CGRect, mode: CropSaveMode) {
        guard let item = library.currentItem, item.kind == .image,
              let cgImage = imageCanvas.currentCGImage else {
            exitCropMode()
            return
        }

        let transform = transformsByURL[item.url] ?? ImageTransform()
        guard let cropped = ImageCache.shared.cropImage(cgImage, transform: transform, normalizedTopLeftRect: rect) else {
            exitCropMode()
            toastView.show("Errore durante il ritaglio")
            return
        }

        exitCropMode()
        saveEditedImage(
            cropped,
            sourceItem: item,
            mode: mode,
            copySuffix: "crop",
            overwriteToast: "Ritaglio salvato (\(cropped.width) × \(cropped.height) px)"
        )
    }

    // MARK: - Edit Adjustments Sidebar, Red-Eye & Batch Apply

    @objc func toggleEditSidebar() {
        if isEditSidebarVisible {
            closeEditSidebar()
            return
        }
        guard let item = library.currentItem, item.kind == .image,
              imageCanvas.currentCGImage != nil else {
            return
        }
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }

        isEditSidebarVisible = true
        editSidebar.isHidden = false
        editSidebar.configure(
            adjustments: currentAdjustments,
            canOverwrite: ImageCache.shared.canOverwrite(url: item.url)
        )

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            editSidebarWidthConstraint.animator().constant = 296
            rootView.layoutSubtreeIfNeeded()
        }
        updateUIState()
    }

    private func closeEditSidebar() {
        guard isEditSidebarVisible else { return }
        isEditSidebarVisible = false
        editSidebar.deactivateRedEyeTool()
        imageCanvas.isRedEyeClickMode = false

        // Discard unsaved adjustments preview when closing sidebar
        currentAdjustments = PhotoAdjustments()
        lastRenderedPreviewCG = nil
        imageCanvas.setFilteredPreviewImage(nil)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            editSidebarWidthConstraint.animator().constant = 0
            rootView.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if !self.isEditSidebarVisible {
                self.editSidebar.isHidden = true
            }
        })
        updateUIState()
    }

    private func resetActiveAdjustmentsForNewImage() {
        currentAdjustments = PhotoAdjustments()
        lastRenderedPreviewCG = nil
        editPreviewGeneration += 1
        imageCanvas.isRedEyeClickMode = false
        CoreImageProcessor.shared.clearPreviewCache()
        if isEditSidebarVisible, let item = library.currentItem, item.kind == .image {
            editSidebar.configure(
                adjustments: currentAdjustments,
                canOverwrite: ImageCache.shared.canOverwrite(url: item.url)
            )
        }
    }

    private func renderAdjustmentPreview() {
        guard let cg = imageCanvas.currentCGImage else { return }
        editPreviewGeneration += 1
        let gen = editPreviewGeneration
        let adj = currentAdjustments

        if adj.isIdentity {
            lastRenderedPreviewCG = nil
            imageCanvas.setFilteredPreviewImage(nil)
            return
        }

        CoreImageProcessor.shared.renderPreview(cgImage: cg, adjustments: adj) { [weak self] preview in
            guard let self = self, self.editPreviewGeneration == gen else { return }
            self.lastRenderedPreviewCG = preview
            self.imageCanvas.setFilteredPreviewImage(preview)
        }
    }

    @objc func openBatchApplySheet() {
        openBatchApply(adjustments: currentAdjustments.forPreset(), selectedPresetID: nil)
    }

    private func openBatchApply(adjustments: PhotoAdjustments, selectedPresetID: UUID?) {
        guard let window = window else { return }
        let imageItems = library.items.filter { $0.kind == .image }
        guard !imageItems.isEmpty else {
            toastView.show("Nessuna immagine nella cartella corrente")
            return
        }
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }

        let sheet = BatchApplySheetController(
            items: imageItems,
            currentURL: library.currentItem?.url,
            currentAdjustments: adjustments,
            selectedPresetID: selectedPresetID
        )
        activeBatchSheet = sheet

        sheet.present(over: window) { [weak self] summary in
            guard let self = self else { return }
            self.activeBatchSheet = nil
            guard let summary = summary, summary.processedCount > 0 else { return }

            switch summary.outputMode {
            case .subfolder:
                self.toastView.show("Batch completato: \(summary.processedCount) foto in Modificate/")
            case .sideBySide:
                self.library.refreshFromDisk()
                self.toastView.show("Batch completato: \(summary.processedCount) copie salvate")
            case .overwrite:
                ImageCache.shared.clearAll()
                self.displayCurrentItem(crossfade: false)
                self.toastView.show("Batch completato: \(summary.processedCount) foto aggiornate")
            }
        }
    }

    // MARK: - EditSidebarViewDelegate

    func editSidebar(_ view: EditSidebarView, didUpdateAdjustments adjustments: PhotoAdjustments) {
        currentAdjustments = adjustments
        renderAdjustmentPreview()
    }

    func editSidebar(_ view: EditSidebarView, didSetComparingOriginal comparing: Bool) {
        if comparing {
            imageCanvas.setFilteredPreviewImage(nil)
            toastView.show("Originale", duration: 0.9)
        } else {
            imageCanvas.setFilteredPreviewImage(lastRenderedPreviewCG)
        }
    }

    func editSidebar(_ view: EditSidebarView, didToggleRedEyeTool active: Bool, radius: Double) {
        currentRedEyeRadius = radius
        imageCanvas.isRedEyeClickMode = active
        if active {
            toastView.show("Clicca sulle pupille rosse sulla foto per correggerle", duration: 2.2)
        }
    }

    func editSidebarDidTapSave(mode: CropSaveMode) {
        guard let item = library.currentItem, item.kind == .image,
              let cgImage = imageCanvas.currentCGImage,
              !currentAdjustments.isIdentity else {
            return
        }

        let transform = transformsByURL[item.url] ?? ImageTransform()
        let adj = currentAdjustments
        loadingIndicator.startAnimation(nil)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rendered = CoreImageProcessor.shared.renderFullResolution(cgImage: cgImage, transform: transform, adjustments: adj)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loadingIndicator.stopAnimation(nil)
                guard let rendered = rendered else {
                    self.toastView.show("Errore durante il salvataggio delle modifiche")
                    return
                }
                self.currentAdjustments = PhotoAdjustments()
                self.lastRenderedPreviewCG = nil
                self.imageCanvas.setFilteredPreviewImage(nil)
                self.saveEditedImage(
                    rendered,
                    sourceItem: item,
                    mode: mode,
                    copySuffix: "edited",
                    overwriteToast: "Modifiche salvate"
                )
            }
        }
    }

    func editSidebarDidTapBatchApply(adjustments: PhotoAdjustments, selectedPresetID: UUID?) {
        openBatchApply(adjustments: adjustments, selectedPresetID: selectedPresetID)
    }

    func editSidebarDidRequestClose() {
        closeEditSidebar()
    }

    @objc func moveCurrentToTrash() {
        guard library.currentItem != nil else { return }
        if isSlideshowRunning { stopSlideshow(silent: true) }
        videoCanvas.stopAndClear()
        let result = library.trashCurrentItem()
        if case .failure(let error) = result {
            toastView.show("Errore Cestino: \(error.localizedDescription)")
        }
    }

    @objc func undoTrash() {
        guard library.canUndoTrash else { return }
        let result = library.undoLastTrash()
        if case .failure(let error) = result {
            toastView.show("Impossibile ripristinare: \(error.localizedDescription)")
        }
    }

    @objc func revealInFinder() {
        guard let item = library.currentItem else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    @objc func copyCurrentImage() {
        guard let item = library.currentItem else { return }
        let pb = NSPasteboard.general
        pb.clearContents()

        if item.kind == .image, let cg = imageCanvas.currentCGImage {
            let transform = transformsByURL[item.url] ?? ImageTransform()
            let finalCG = ImageCache.shared.renderTransformedCGImage(cg, transform: transform) ?? cg
            let rep = NSBitmapImageRep(cgImage: finalCG)
            let nsImage = NSImage(cgImage: finalCG, size: NSSize(width: finalCG.width, height: finalCG.height))

            pb.writeObjects([nsImage])
            if let pngData = rep.representation(using: .png, properties: [:]) {
                pb.setData(pngData, forType: .png)
            }
            toastView.show("Immagine copiata negli appunti")
        } else {
            pb.writeObjects([item.url as NSURL])
            toastView.show("File copiato negli appunti")
        }
    }

    @objc func toggleFilmstrip() {
        isFilmstripVisible.toggle()
        if isFilmstripVisible {
            filmstripView.isHidden = false
            filmstripView.reload(items: library.items, selectedIndex: library.currentIndex)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.filmstripView.scrollToIndex(self.library.currentIndex, animated: false)
            }
        }

        let targetHeight: CGFloat = (isFilmstripVisible && !isChromeHidden) ? 82 : 0
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            filmstripHeightConstraint.animator().constant = targetHeight
            rootView.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if !self.isFilmstripVisible || self.isChromeHidden {
                self.filmstripView.isHidden = true
            }
        })

        updateUIState()
    }

    @objc func cycleInfoOverlay() {
        infoMode = infoMode.next
        updateUIState()
    }

    @objc func toggleChromeVisibility() {
        isChromeHidden.toggle()
        let barHeight: CGFloat = isChromeHidden ? 0 : 56
        let stripHeight: CGFloat = (!isChromeHidden && isFilmstripVisible) ? 82 : 0

        if !isChromeHidden {
            controlBar.isHidden = false
            if isFilmstripVisible { filmstripView.isHidden = false }
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            controlBarHeightConstraint.animator().constant = barHeight
            filmstripHeightConstraint.animator().constant = stripHeight
            rootView.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            guard let self = self else { return }
            if self.isChromeHidden {
                self.controlBar.isHidden = true
                self.filmstripView.isHidden = true
            }
        })

        updateInfoOverlay()
    }

    @objc func toggleFullscreen() {
        window?.toggleFullScreen(nil)
    }

    // MARK: - Slideshow

    @objc func toggleSlideshow() {
        if isSlideshowRunning {
            stopSlideshow(silent: false)
        } else {
            startSlideshow()
        }
    }

    func startSlideshow() {
        guard library.count > 1 else {
            toastView.show("Servono almeno 2 file per la presentazione")
            return
        }
        isSlideshowRunning = true
        if library.currentItem?.kind == .video {
            videoCanvas.setLooping(false)
        } else {
            scheduleSlideshowTick()
        }
        updateUIState()
        toastView.show("Presentazione avviata (\(Int(slideshowInterval))s)")
    }

    func stopSlideshow(silent: Bool = false) {
        guard isSlideshowRunning else { return }
        isSlideshowRunning = false
        slideshowTimer?.invalidate()
        slideshowTimer = nil
        if library.currentItem?.kind == .video {
            videoCanvas.setLooping(true)
        }
        updateUIState()
        if !silent {
            toastView.show("Presentazione interrotta")
        }
    }

    private func scheduleSlideshowTick() {
        slideshowTimer?.invalidate()
        slideshowTimer = Timer.scheduledTimer(withTimeInterval: slideshowInterval, repeats: false) { [weak self] _ in
            guard let self = self, self.isSlideshowRunning else { return }
            self.library.goNext(wrap: true)
            if self.library.currentItem?.kind == .image {
                self.scheduleSlideshowTick()
            }
        }
    }

    // MARK: - Keyboard Handling

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Don't hijack typing if a text input ever has focus
        if window?.firstResponder is NSTextView {
            return false
        }

        // When cropping, Esc cancels and Return saves a copy
        if isCropping {
            if event.keyCode == 53 { // Escape
                exitCropMode()
                return true
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                cropOverlay.triggerConfirm(mode: .saveCopy)
                return true
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased(), ch == "c", !mods.contains(.command) {
                exitCropMode()
                return true
            }
            return true
        }

        // Command + Backspace -> Trash
        if mods == .command && (event.keyCode == 51 || event.keyCode == 117) {
            moveCurrentToTrash()
            return true
        }

        // Ignore other Command shortcuts so NSMenu handles them
        if mods.contains(.command) || mods.contains(.control) {
            return false
        }

        switch event.keyCode {
        case 124: // Right arrow
            navigateNext()
            return true
        case 123: // Left arrow
            navigatePrevious()
            return true
        case 115: // Home
            navigateFirst()
            return true
        case 119: // End
            navigateLast()
            return true
        case 121: // Page Down
            navigateNext()
            return true
        case 116: // Page Up
            navigatePrevious()
            return true
        case 36, 76: // Return / Enter -> Toggle Fullscreen
            toggleFullscreen()
            return true
        case 53: // Escape
            if isEditSidebarVisible {
                closeEditSidebar()
                return true
            }
            if isSlideshowRunning {
                stopSlideshow(silent: false)
                return true
            }
            if isFullscreen {
                toggleFullscreen()
                return true
            }
            return false
        case 51, 117: // Backspace / Forward Delete -> Trash
            moveCurrentToTrash()
            return true
        case 49: // Space
            if library.currentItem?.kind == .video {
                videoCanvas.togglePlayPause()
            } else {
                toggleSlideshow()
            }
            return true
        case 48: // Tab -> Hide/Show chrome
            toggleChromeVisibility()
            return true
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch chars {
        case "f":
            toggleFullscreen()
            return true
        case "d":
            navigateNext()
            return true
        case "a":
            toggleEditSidebar()
            return true
        case "b":
            openBatchApplySheet()
            return true
        case "r":
            if mods.contains(.shift) {
                rotateLeft()
            } else {
                rotateRight()
            }
            return true
        case "l":
            rotateLeft()
            return true
        case "h":
            flipHorizontal()
            return true
        case "v":
            flipVertical()
            return true
        case "c":
            toggleCropMode()
            return true
        case "e":
            openResizeSheet()
            return true
        case "t":
            toggleFilmstrip()
            return true
        case "i":
            cycleInfoOverlay()
            return true
        case "s":
            toggleSlideshow()
            return true
        case "m":
            if library.currentItem?.kind == .video {
                videoCanvas.toggleMute()
                toastView.show(videoCanvas.isMuted ? "Audio disattivato" : "Audio attivo")
                return true
            }
            return false
        case "+", "=":
            zoomIn()
            return true
        case "-", "_":
            zoomOut()
            return true
        case "0":
            zoomToFit()
            return true
        case "1":
            zoomActualSize()
            return true
        default:
            return false
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidEnterFullScreen(_ notification: Notification) {
        isFullscreen = true
        updateUIState()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        isFullscreen = false
        updateUIState()
    }

    func windowWillClose(_ notification: Notification) {
        stopSlideshow(silent: true)
        videoCanvas.stopAndClear()
    }

    // MARK: - ImageCanvasViewDelegate

    func imageCanvasDidDoubleClick(_ view: ImageCanvasView) {
        toggleFullscreen()
    }

    func imageCanvasDidRequestNext(_ view: ImageCanvasView) {
        navigateNext()
    }

    func imageCanvasDidRequestPrevious(_ view: ImageCanvasView) {
        navigatePrevious()
    }

    func imageCanvas(_ view: ImageCanvasView, didDropURLs urls: [URL]) {
        open(urls: urls)
    }

    func imageCanvas(_ view: ImageCanvasView, didUpdateZoom zoomPercent: Int, isFit: Bool) {
        currentZoomPercent = zoomPercent
        currentIsFit = isFit
        updateUIState()
    }

    func imageCanvasDidUpdateLayout(_ view: ImageCanvasView) {
        if isCropping {
            cropOverlay.updateImageRect(view.displayedImageRect, pixelSize: view.orientedImagePixelSize)
        }
    }

    func imageCanvas(_ view: ImageCanvasView, didClickRedEyeAtNormalizedTopLeft point: CGPoint) {
        guard isEditSidebarVisible else { return }
        let spot = RedEyePoint(x: Double(point.x), y: Double(point.y), radius: currentRedEyeRadius)
        editSidebar.appendManualRedEyePoint(spot)
    }

    // MARK: - VideoCanvasViewDelegate

    func videoCanvasDidDoubleClick(_ view: VideoCanvasView) {
        toggleFullscreen()
    }

    func videoCanvasDidFinishPlayback(_ view: VideoCanvasView) {
        if isSlideshowRunning {
            library.goNext(wrap: true)
            if library.currentItem?.kind == .image {
                scheduleSlideshowTick()
            }
        }
    }

    func videoCanvas(_ view: VideoCanvasView, didDropURLs urls: [URL]) {
        open(urls: urls)
    }

    func videoCanvasPlaybackStateChanged(_ view: VideoCanvasView, isPlaying: Bool) {
        isVideoPlaying = isPlaying
        updateUIState()
    }

    // MARK: - FilmstripViewDelegate

    func filmstripView(_ view: FilmstripView, didSelectIndex index: Int) {
        exitCropMode()
        if isSlideshowRunning { stopSlideshow(silent: true) }
        library.select(index: index)
    }

    // MARK: - ControlBarViewDelegate

    func controlBarDidTapPrevious() { navigatePrevious() }
    func controlBarDidTapNext() { navigateNext() }
    func controlBarDidTapPrimaryPlay() {
        if isSlideshowRunning {
            stopSlideshow(silent: false)
        } else if library.currentItem?.kind == .video {
            videoCanvas.togglePlayPause()
        } else {
            startSlideshow()
        }
    }
    func controlBarDidTapZoomIn() { zoomIn() }
    func controlBarDidTapZoomOut() { zoomOut() }
    func controlBarDidTapZoomToggle() { imageCanvas.toggleFitAndActual() }
    func controlBarDidTapRotateLeft() { rotateLeft() }
    func controlBarDidTapRotateRight() { rotateRight() }
    func controlBarDidTapFlipHorizontal() { flipHorizontal() }
    func controlBarDidTapCrop() { toggleCropMode() }
    func controlBarDidTapResize() { openResizeSheet() }
    func controlBarDidTapAdjust() { toggleEditSidebar() }
    func controlBarDidTapSaveTransform() { saveCurrentTransform() }
    func controlBarDidTapFilmstrip() { toggleFilmstrip() }
    func controlBarDidTapInfo() { cycleInfoOverlay() }
    func controlBarDidTapRevealInFinder() { revealInFinder() }
    func controlBarDidTapCopy() { copyCurrentImage() }
    func controlBarDidTapFullscreen() { toggleFullscreen() }
    func controlBarDidTapTrash() { moveCurrentToTrash() }
}
