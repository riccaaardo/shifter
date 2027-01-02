import AppKit

enum BatchOutputMode: Int {
    case subfolder = 0
    case sideBySide = 1
    case overwrite = 2
}

struct BatchApplySummary {
    let processedCount: Int
    let failedCount: Int
    let outputMode: BatchOutputMode
    let outputFolderURL: URL?
}

final class BatchApplySheetController: NSObject {
    private let sheetWindow: NSWindow
    private let imageItems: [MediaItem]
    private let currentURL: URL?
    private let currentAdjustments: PhotoAdjustments
    private let initialPresetID: UUID?

    private var completion: ((BatchApplySummary?) -> Void)?
    private var selectedIndices: Set<Int> = []
    private var lastClickedIndex: Int? = nil

    private let presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let summaryLabel = NSTextField(labelWithString: "")
    private let selectionCountLabel = NSTextField(labelWithString: "")
    private let gridScrollView = NSScrollView()
    private let gridView = BatchPhotoGridView()
    private let outputModeControl = NSSegmentedControl()
    private let outputHintLabel = NSTextField(labelWithString: "")
    private let progressBar = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "")
    private let cancelButton = NSButton(title: "Annulla", target: nil, action: nil)
    private let revealButton = NSButton(title: "Mostra nel Finder", target: nil, action: nil)
    private let applyButton = NSButton(title: "Applica", target: nil, action: nil)

    private var presetChoices: [(title: String, adjustments: PhotoAdjustments, presetID: UUID?)] = []
    private var isProcessing: Bool = false
    private var isCancelled: Bool = false
    private var lastSummary: BatchApplySummary? = nil

    init(
        items: [MediaItem],
        currentURL: URL?,
        currentAdjustments: PhotoAdjustments,
        selectedPresetID: UUID?
    ) {
        self.imageItems = items.filter { $0.kind == .image }
        self.currentURL = currentURL
        self.currentAdjustments = currentAdjustments.forPreset()
        self.initialPresetID = selectedPresetID

        // Start with all images selected (1-click apply to folder, or Shift+Click to pick a block)
        self.selectedIndices = Set(0..<self.imageItems.count)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 670, height: 570),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 1.0)
        window.isReleasedWhenClosed = false
        self.sheetWindow = window

        super.init()
        buildPresetChoices()
        buildUI()
        updatePresetSummary()
        updateSelectionUI()
    }

    func present(over parentWindow: NSWindow, completion: @escaping (BatchApplySummary?) -> Void) {
        self.completion = completion
        parentWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.completion = nil
        }
    }

    private func buildPresetChoices() {
        presetChoices.removeAll()

        if !currentAdjustments.isIdentity {
            presetChoices.append((title: "Regolazioni correnti", adjustments: currentAdjustments, presetID: nil))
        }

        for p in PresetStore.shared.userPresets {
            presetChoices.append((title: "★ \(p.name)", adjustments: p.adjustments, presetID: p.id))
        }

        for p in PresetStore.shared.builtInPresets {
            presetChoices.append((title: p.name, adjustments: p.adjustments, presetID: p.id))
        }
    }

    private func buildUI() {
        let content = NSView(frame: sheetWindow.contentRect(forFrameRect: sheetWindow.frame))
        sheetWindow.contentView = content

        let titleLabel = NSTextField(labelWithString: "Applica preset a un blocco di foto")
        titleLabel.font = NSFont.systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = .white

        // Preset selector row
        let presetLabel = NSTextField(labelWithString: "Preset:")
        presetLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        presetLabel.textColor = NSColor(calibratedWhite: 0.84, alpha: 1.0)

        presetPopup.controlSize = .regular
        for choice in presetChoices {
            presetPopup.addItem(withTitle: choice.title)
        }
        if let initID = initialPresetID,
           let idx = presetChoices.firstIndex(where: { $0.presetID == initID }) {
            presetPopup.selectItem(at: idx)
        } else {
            presetPopup.selectItem(at: 0)
        }
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)

        let presetRow = NSStackView(views: [presetLabel, presetPopup])
        presetRow.orientation = .horizontal
        presetRow.alignment = .centerY
        presetRow.spacing = 8

        summaryLabel.font = NSFont.systemFont(ofSize: 11.5)
        summaryLabel.textColor = NSColor(calibratedWhite: 0.62, alpha: 1.0)
        summaryLabel.lineBreakMode = .byTruncatingTail

        // Selection toolbar
        let selectAllBtn = NSButton(title: "Seleziona tutte", target: self, action: #selector(selectAll))
        selectAllBtn.bezelStyle = .rounded
        selectAllBtn.controlSize = .small

        let selectNoneBtn = NSButton(title: "Deseleziona tutte", target: self, action: #selector(selectNone))
        selectNoneBtn.bezelStyle = .rounded
        selectNoneBtn.controlSize = .small

        let selectCurrentBtn = NSButton(title: "Solo corrente", target: self, action: #selector(selectOnlyCurrent))
        selectCurrentBtn.bezelStyle = .rounded
        selectCurrentBtn.controlSize = .small

        selectionCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        selectionCountLabel.textColor = NSColor(calibratedRed: 0.48, green: 0.78, blue: 1.0, alpha: 1.0)

        let spacer1 = NSView()
        spacer1.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let selectToolbar = NSStackView(views: [selectAllBtn, selectNoneBtn, selectCurrentBtn, spacer1, selectionCountLabel])
        selectToolbar.orientation = .horizontal
        selectToolbar.alignment = .centerY
        selectToolbar.spacing = 6

        // Visual thumbnail grid
        gridScrollView.translatesAutoresizingMaskIntoConstraints = false
        gridScrollView.wantsLayer = true
        gridScrollView.layer?.cornerRadius = 8
        gridScrollView.layer?.borderWidth = 1
        gridScrollView.layer?.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        gridScrollView.drawsBackground = true
        gridScrollView.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0)
        gridScrollView.hasVerticalScroller = true
        gridScrollView.hasHorizontalScroller = false
        gridScrollView.autohidesScrollers = true
        gridScrollView.scrollerStyle = .overlay
        gridScrollView.documentView = gridView

        gridView.configure(items: imageItems, selected: selectedIndices, containerWidth: 630)
        gridView.onToggleIndex = { [weak self] idx, isShift in
            self?.handleGridClick(index: idx, shiftHeld: isShift)
        }

        let tipLabel = NSTextField(labelWithString: "Clicca per selezionare/deselezionare · Shift+Click per selezionare un intervallo")
        tipLabel.font = NSFont.systemFont(ofSize: 10.5)
        tipLabel.textColor = NSColor(calibratedWhite: 0.50, alpha: 1.0)

        // Output destination mode
        let outTitle = NSTextField(labelWithString: "Salvataggio:")
        outTitle.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        outTitle.textColor = NSColor(calibratedWhite: 0.84, alpha: 1.0)

        outputModeControl.segmentCount = 3
        outputModeControl.setLabel("Sottocartella \"Modificate/\"", forSegment: 0)
        outputModeControl.setLabel("Copie (_edited)", forSegment: 1)
        outputModeControl.setLabel("Sovrascrivi originali", forSegment: 2)
        outputModeControl.selectedSegment = BatchOutputMode.subfolder.rawValue
        outputModeControl.segmentStyle = .rounded
        outputModeControl.target = self
        outputModeControl.action = #selector(outputModeChanged)

        let outRow = NSStackView(views: [outTitle, outputModeControl])
        outRow.orientation = .horizontal
        outRow.alignment = .centerY
        outRow.spacing = 8

        outputHintLabel.font = NSFont.systemFont(ofSize: 11)
        outputHintLabel.textColor = NSColor(calibratedWhite: 0.58, alpha: 1.0)

        // Progress bar & status
        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.doubleValue = 0
        progressBar.isHidden = true

        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        statusLabel.textColor = NSColor(calibratedWhite: 0.78, alpha: 1.0)
        statusLabel.isHidden = true

        // Bottom buttons
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(tapCancel)

        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(tapRevealOutput)
        revealButton.isHidden = true

        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"
        applyButton.bezelColor = .controlAccentColor
        applyButton.target = self
        applyButton.action = #selector(tapApply)

        let spacer2 = NSView()
        spacer2.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footerRow = NSStackView(views: [cancelButton, spacer2, revealButton, applyButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8

        let mainStack = NSStackView(views: [
            titleLabel,
            presetRow,
            summaryLabel,
            selectToolbar,
            gridScrollView,
            tipLabel,
            outRow,
            outputHintLabel,
            progressBar,
            statusLabel,
            footerRow
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 8
        mainStack.setCustomSpacing(12, after: titleLabel)
        mainStack.setCustomSpacing(4, after: presetRow)
        mainStack.setCustomSpacing(10, after: summaryLabel)
        mainStack.setCustomSpacing(4, after: gridScrollView)
        mainStack.setCustomSpacing(10, after: tipLabel)
        mainStack.setCustomSpacing(4, after: outRow)
        mainStack.setCustomSpacing(12, after: outputHintLabel)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            mainStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            mainStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            mainStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),

            presetRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            selectToolbar.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            gridScrollView.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            gridScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 230),
            progressBar.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
        ])

        outputModeChanged()
    }

    private func selectedAdjustments() -> PhotoAdjustments {
        let idx = presetPopup.indexOfSelectedItem
        guard idx >= 0 && idx < presetChoices.count else { return PhotoAdjustments() }
        return presetChoices[idx].adjustments
    }

    private func updatePresetSummary() {
        let adj = selectedAdjustments()
        summaryLabel.stringValue = adj.summaryText
        updateApplyButton()
    }

    private func updateSelectionUI() {
        gridView.updateSelected(selectedIndices)
        selectionCountLabel.stringValue = "\(selectedIndices.count) di \(imageItems.count) foto selezionate"
        updateApplyButton()
    }

    private func updateApplyButton() {
        let count = selectedIndices.count
        let adj = selectedAdjustments()
        applyButton.title = count == 1 ? "Applica a 1 foto" : "Applica a \(count) foto"
        applyButton.isEnabled = !isProcessing && count > 0 && !adj.isIdentity
    }

    private func handleGridClick(index: Int, shiftHeld: Bool) {
        guard !isProcessing, index >= 0 && index < imageItems.count else { return }

        if shiftHeld, let anchor = lastClickedIndex {
            let low = min(anchor, index)
            let high = max(anchor, index)
            let shouldSelect = !selectedIndices.contains(index)
            for i in low...high {
                if shouldSelect {
                    selectedIndices.insert(i)
                } else {
                    selectedIndices.remove(i)
                }
            }
        } else {
            if selectedIndices.contains(index) {
                selectedIndices.remove(index)
            } else {
                selectedIndices.insert(index)
            }
        }
        lastClickedIndex = index
        updateSelectionUI()
    }

    // MARK: - Actions

    @objc private func presetChanged() {
        updatePresetSummary()
    }

    @objc private func selectAll() {
        guard !isProcessing else { return }
        selectedIndices = Set(0..<imageItems.count)
        updateSelectionUI()
    }

    @objc private func selectNone() {
        guard !isProcessing else { return }
        selectedIndices.removeAll()
        updateSelectionUI()
    }

    @objc private func selectOnlyCurrent() {
        guard !isProcessing else { return }
        selectedIndices.removeAll()
        if let cur = currentURL,
           let idx = imageItems.firstIndex(where: { $0.url == cur }) {
            selectedIndices.insert(idx)
        }
        updateSelectionUI()
    }

    @objc private func outputModeChanged() {
        let mode = BatchOutputMode(rawValue: outputModeControl.selectedSegment) ?? .subfolder
        switch mode {
        case .subfolder:
            outputHintLabel.stringValue = "Salva le foto elaborate nella sottocartella \"Modificate/\" senza toccare gli originali."
            outputHintLabel.textColor = NSColor(calibratedWhite: 0.58, alpha: 1.0)
        case .sideBySide:
            outputHintLabel.stringValue = "Salva copie affiancate nella stessa cartella (es. foto_edited.jpg) senza toccare gli originali."
            outputHintLabel.textColor = NSColor(calibratedWhite: 0.58, alpha: 1.0)
        case .overwrite:
            outputHintLabel.stringValue = "Attenzione: sovrascrive direttamente i file selezionati (i RAW/SVG vengono salvati come copia PNG)."
            outputHintLabel.textColor = .systemOrange
        }
    }

    @objc private func tapCancel() {
        if isProcessing {
            isCancelled = true
            statusLabel.stringValue = "Annullamento in corso…"
            cancelButton.isEnabled = false
            return
        }
        dismiss(summary: lastSummary)
    }

    @objc private func tapRevealOutput() {
        if let folder = lastSummary?.outputFolderURL {
            NSWorkspace.shared.open(folder)
        }
    }

    @objc private func tapApply() {
        let indices = selectedIndices.sorted()
        guard !indices.isEmpty else { return }

        let targets = indices.map { imageItems[$0] }
        let adjustments = selectedAdjustments()
        let mode = BatchOutputMode(rawValue: outputModeControl.selectedSegment) ?? .subfolder

        isProcessing = true
        isCancelled = false
        presetPopup.isEnabled = false
        outputModeControl.isEnabled = false
        applyButton.isEnabled = false
        revealButton.isHidden = true
        cancelButton.title = "Interrompi"

        progressBar.isHidden = false
        progressBar.minValue = 0
        progressBar.maxValue = Double(targets.count)
        progressBar.doubleValue = 0
        statusLabel.isHidden = false
        statusLabel.textColor = NSColor(calibratedWhite: 0.80, alpha: 1.0)
        statusLabel.stringValue = "Preparazione elaborazione di \(targets.count) foto…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            var processed = 0
            var failed = 0
            var outputSubfolderURL: URL? = nil

            if mode == .subfolder, let firstDir = targets.first?.url.deletingLastPathComponent() {
                let sub = firstDir.appendingPathComponent("Modificate", isDirectory: true)
                try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                outputSubfolderURL = sub
            }

            for (step, item) in targets.enumerated() {
                if self.isCancelled {
                    break
                }

                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "Elaborazione \(step + 1) di \(targets.count): \(item.fileName)…"
                }

                autoreleasepool {
                    if let cg = self.decodeFullImageSync(item: item),
                       let rendered = CoreImageProcessor.shared.renderFullResolution(cgImage: cg, transform: ImageTransform(), adjustments: adjustments) {
                        let destURL = self.destinationURL(for: item.url, mode: mode, subfolder: outputSubfolderURL)
                        do {
                            try ImageCache.shared.saveCGImage(rendered, to: destURL)
                            processed += 1
                        } catch {
                            failed += 1
                        }
                    } else {
                        failed += 1
                    }
                }

                DispatchQueue.main.async {
                    self.progressBar.doubleValue = Double(step + 1)
                }
            }

            let summary = BatchApplySummary(
                processedCount: processed,
                failedCount: failed,
                outputMode: mode,
                outputFolderURL: outputSubfolderURL
            )

            DispatchQueue.main.async {
                self.isProcessing = false
                self.lastSummary = summary
                self.presetPopup.isEnabled = true
                self.outputModeControl.isEnabled = true
                self.cancelButton.isEnabled = true
                self.cancelButton.title = "Chiudi"
                self.updateApplyButton()

                if self.isCancelled {
                    self.statusLabel.stringValue = "Interrotto: \(processed) foto elaborate."
                    self.statusLabel.textColor = .systemOrange
                } else if failed == 0 {
                    let loc = mode == .subfolder ? " in \"Modificate/\"" : ""
                    self.statusLabel.stringValue = "Completato: \(processed) foto salvate\(loc)."
                    self.statusLabel.textColor = .systemGreen
                } else {
                    self.statusLabel.stringValue = "Completato: \(processed) salvate, \(failed) non riuscite."
                    self.statusLabel.textColor = .systemOrange
                }

                if mode == .subfolder && processed > 0 && outputSubfolderURL != nil {
                    self.revealButton.isHidden = false
                }
            }
        }
    }

    private func destinationURL(for sourceURL: URL, mode: BatchOutputMode, subfolder: URL?) -> URL {
        switch mode {
        case .subfolder:
            let dir = subfolder ?? sourceURL.deletingLastPathComponent()
            let stem = sourceURL.deletingPathExtension().lastPathComponent
            let origExt = sourceURL.pathExtension.lowercased()
            let ext = ImageCache.writableExtensions.contains(origExt) ? origExt : "png"
            return dir.appendingPathComponent("\(stem).\(ext)")

        case .sideBySide:
            return ImageCache.shared.uniqueCopyURL(for: sourceURL, suffix: "edited")

        case .overwrite:
            if ImageCache.shared.canOverwrite(url: sourceURL) {
                return sourceURL
            }
            return ImageCache.shared.uniqueCopyURL(for: sourceURL, suffix: "edited")
        }
    }

    private func decodeFullImageSync(item: MediaItem) -> CGImage? {
        if let cached = ImageCache.shared.cachedImage(for: item.url) {
            return cached.firstFrame
        }
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let rawW = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let maxSide = max(rawW, rawH)
        if maxSide > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: min(maxSide, 12000)
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                return cg
            }
        }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private func dismiss(summary: BatchApplySummary?) {
        let cb = completion
        completion = nil
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            sheetWindow.orderOut(nil)
        }
        cb?(summary)
    }
}

// MARK: - Virtualized Thumbnail Grid for Batch Selection

private final class BatchPhotoGridView: NSView {
    var onToggleIndex: ((Int, Bool) -> Void)?

    private var items: [MediaItem] = []
    private var selected: Set<Int> = []
    private var thumbnails: [URL: NSImage] = [:]
    private var requested: Set<URL> = []

    private let cellW: CGFloat = 112
    private let cellH: CGFloat = 104
    private let spacing: CGFloat = 10
    private let padding: CGFloat = 12
    private var columns: Int = 5

    override var isFlipped: Bool { true }

    func configure(items: [MediaItem], selected: Set<Int>, containerWidth: CGFloat) {
        self.items = items
        self.selected = selected
        self.columns = max(1, Int(floor((containerWidth - padding * 2 + spacing) / (cellW + spacing))))
        let rows = items.isEmpty ? 1 : Int(ceil(Double(items.count) / Double(columns)))
        let totalH = max(220, padding * 2 + CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * spacing)
        frame = NSRect(x: 0, y: 0, width: containerWidth, height: totalH)
        needsDisplay = true
    }

    func updateSelected(_ newSelected: Set<Int>) {
        self.selected = newSelected
        needsDisplay = true
    }

    private func rectForCell(at index: Int) -> NSRect {
        let row = index / columns
        let col = index % columns
        let x = padding + CGFloat(col) * (cellW + spacing)
        let y = padding + CGFloat(row) * (cellH + spacing)
        return NSRect(x: x, y: y, width: cellW, height: cellH)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !items.isEmpty else { return }

        let rowStride = cellH + spacing
        let firstRow = max(0, Int(floor((dirtyRect.minY - padding) / rowStride)))
        let lastRow = max(0, Int(ceil((dirtyRect.maxY - padding) / rowStride)))
        let firstIdx = max(0, firstRow * columns)
        let lastIdx = min(items.count - 1, (lastRow + 1) * columns - 1)
        guard firstIdx <= lastIdx else { return }

        let nameParagraph = NSMutableParagraphStyle()
        nameParagraph.alignment = .center
        nameParagraph.lineBreakMode = .byTruncatingMiddle

        for idx in firstIdx...lastIdx {
            let item = items[idx]
            let cell = rectForCell(at: idx)
            let isSel = selected.contains(idx)

            // Card background
            let cardPath = NSBezierPath(roundedRect: cell, xRadius: 7, yRadius: 7)
            if isSel {
                NSColor.controlAccentColor.withAlphaComponent(0.20).setFill()
            } else {
                NSColor(calibratedWhite: 0.14, alpha: 1.0).setFill()
            }
            cardPath.fill()

            // Thumbnail box
            let thumbRect = NSRect(x: cell.minX + 5, y: cell.minY + 5, width: cell.width - 10, height: 74)
            let thumbPath = NSBezierPath(roundedRect: thumbRect, xRadius: 5, yRadius: 5)
            NSColor(calibratedWhite: 0.10, alpha: 1.0).setFill()
            thumbPath.fill()

            if let thumb = thumbnails[item.url] {
                NSGraphicsContext.saveGraphicsState()
                thumbPath.addClip()
                let drawRect = aspectFillRect(for: thumb.size, inside: thumbRect)
                thumb.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: isSel ? 1.0 : 0.60, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
                NSGraphicsContext.restoreGraphicsState()
            } else {
                requestThumbIfNeeded(item: item)
            }

            // Selection border
            if isSel {
                NSColor.controlAccentColor.setStroke()
                cardPath.lineWidth = 2.0
                cardPath.stroke()
            } else {
                NSColor(calibratedWhite: 1.0, alpha: 0.08).setStroke()
                cardPath.lineWidth = 1.0
                cardPath.stroke()
            }

            // Checkmark badge top-right of thumbnail
            let badgeSize: CGFloat = 18
            let badgeRect = NSRect(x: thumbRect.maxX - badgeSize - 4, y: thumbRect.minY + 4, width: badgeSize, height: badgeSize)
            if isSel {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(ovalIn: badgeRect).fill()
                let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
                    .applying(.init(paletteColors: [.white]))
                if let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                    check.draw(in: badgeRect.insetBy(dx: 3.5, dy: 3.5))
                }
            } else {
                NSColor.black.withAlphaComponent(0.45).setFill()
                NSBezierPath(ovalIn: badgeRect).fill()
                NSColor.white.withAlphaComponent(0.60).setStroke()
                let ring = NSBezierPath(ovalIn: badgeRect)
                ring.lineWidth = 1.2
                ring.stroke()
            }

            // Filename
            let textRect = NSRect(x: cell.minX + 4, y: thumbRect.maxY + 4, width: cell.width - 8, height: 18)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 10.5, weight: isSel ? .medium : .regular),
                .foregroundColor: isSel ? NSColor.white : NSColor(calibratedWhite: 0.65, alpha: 1.0),
                .paragraphStyle: nameParagraph
            ]
            (item.fileName as NSString).draw(in: textRect, withAttributes: attrs)
        }
    }

    private func requestThumbIfNeeded(item: MediaItem) {
        let url = item.url
        guard !requested.contains(url) else { return }
        requested.insert(url)
        ImageCache.shared.loadThumbnail(for: item, maxPixelSize: 180) { [weak self] img in
            guard let self = self, let img = img else { return }
            self.thumbnails[url] = img
            if let idx = self.items.firstIndex(where: { $0.url == url }) {
                self.setNeedsDisplay(self.rectForCell(at: idx))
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
        let col = Int(floor((pt.x - padding) / (cellW + spacing)))
        let row = Int(floor((pt.y - padding) / (cellH + spacing)))
        guard col >= 0 && col < columns && row >= 0 else { return }
        let idx = row * columns + col
        if idx >= 0 && idx < items.count && rectForCell(at: idx).contains(pt) {
            let shift = event.modifierFlags.contains(.shift)
            onToggleIndex?(idx, shift)
        }
    }
}
