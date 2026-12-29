import AppKit

struct ResizeResult {
    let targetWidth: Int
    let targetHeight: Int
    let mode: CropSaveMode
}

final class ResizeSheetController: NSObject, NSTextFieldDelegate {
    private let sheetWindow: NSWindow
    private let originalWidth: Int
    private let originalHeight: Int
    private let aspectRatio: Double
    private let canOverwrite: Bool
    private var completion: ((ResizeResult?) -> Void)?

    private let modeControl = NSSegmentedControl()
    private let widthField = NSTextField()
    private let heightField = NSTextField()
    private let widthUnitLabel = NSTextField(labelWithString: "px")
    private let heightUnitLabel = NSTextField(labelWithString: "px")
    private let lockAspectCheckbox = NSButton(checkboxWithTitle: "Mantieni proporzioni", target: nil, action: nil)
    private let previewLabel = NSTextField(labelWithString: "")
    private let overwriteButton = NSButton(title: "Sovrascrivi", target: nil, action: nil)
    private let saveCopyButton = NSButton(title: "Salva copia", target: nil, action: nil)

    private var isPercentMode: Bool { modeControl.selectedSegment == 1 }
    private var isSyncingFields: Bool = false

    private let maxDimension: Int = 16000

    init(fileName: String, currentWidth: Int, currentHeight: Int, canOverwrite: Bool) {
        self.originalWidth = max(1, currentWidth)
        self.originalHeight = max(1, currentHeight)
        self.aspectRatio = Double(self.originalWidth) / Double(self.originalHeight)
        self.canOverwrite = canOverwrite

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 410, height: 296),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 1.0)
        window.isReleasedWhenClosed = false
        self.sheetWindow = window

        super.init()
        buildUI(fileName: fileName)
        updatePreviewAndValidation()
    }

    func present(over parentWindow: NSWindow, completion: @escaping (ResizeResult?) -> Void) {
        self.completion = completion
        parentWindow.beginSheet(sheetWindow) { [weak self] _ in
            self?.completion = nil
        }
        sheetWindow.makeFirstResponder(widthField)
        widthField.selectText(nil)
    }

    private func buildUI(fileName: String) {
        let content = NSView(frame: sheetWindow.contentRect(forFrameRect: sheetWindow.frame))
        sheetWindow.contentView = content

        let titleLabel = NSTextField(labelWithString: "Ridimensiona immagine")
        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .white

        let subtitleLabel = NSTextField(labelWithString: "\(fileName)  ·  Attuale: \(originalWidth) × \(originalHeight) px")
        subtitleLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = NSColor(calibratedWhite: 0.65, alpha: 1.0)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        modeControl.segmentCount = 2
        modeControl.setLabel("Pixel", forSegment: 0)
        modeControl.setLabel("Percentuale (%)", forSegment: 1)
        modeControl.selectedSegment = 0
        modeControl.segmentStyle = .rounded
        modeControl.target = self
        modeControl.action = #selector(modeChanged)

        // Width & Height inputs
        let wTitle = NSTextField(labelWithString: "Larghezza:")
        wTitle.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        wTitle.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)

        let hTitle = NSTextField(labelWithString: "Altezza:")
        hTitle.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        hTitle.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)

        configureNumericField(widthField, initial: "\(originalWidth)")
        configureNumericField(heightField, initial: "\(originalHeight)")

        widthUnitLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        widthUnitLabel.textColor = NSColor(calibratedWhite: 0.62, alpha: 1.0)
        heightUnitLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        heightUnitLabel.textColor = NSColor(calibratedWhite: 0.62, alpha: 1.0)

        let dimsRow = NSStackView(views: [wTitle, widthField, widthUnitLabel, makeSpacer(width: 12), hTitle, heightField, heightUnitLabel])
        dimsRow.orientation = .horizontal
        dimsRow.alignment = .centerY
        dimsRow.spacing = 6

        lockAspectCheckbox.state = .on
        lockAspectCheckbox.target = self
        lockAspectCheckbox.action = #selector(lockAspectToggled)

        // Quick preset buttons (Paint / web friendly)
        let presetsLabel = NSTextField(labelWithString: "Rapidi:")
        presetsLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        presetsLabel.textColor = NSColor(calibratedWhite: 0.60, alpha: 1.0)

        let presetSpecs: [(String, Selector)] = [
            ("50%", #selector(preset50)),
            ("75%", #selector(preset75)),
            ("1920px", #selector(preset1920)),
            ("1280px", #selector(preset1280)),
            ("800px", #selector(preset800))
        ]
        var presetViews: [NSView] = [presetsLabel]
        for (label, sel) in presetSpecs {
            let btn = NSButton(title: label, target: self, action: sel)
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            presetViews.append(btn)
        }
        let presetsRow = NSStackView(views: presetViews)
        presetsRow.orientation = .horizontal
        presetsRow.alignment = .centerY
        presetsRow.spacing = 6

        previewLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        previewLabel.textColor = NSColor(calibratedWhite: 0.85, alpha: 1.0)

        let cancelButton = NSButton(title: "Annulla", target: self, action: #selector(tapCancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"

        overwriteButton.bezelStyle = .rounded
        overwriteButton.target = self
        overwriteButton.action = #selector(tapOverwrite)
        overwriteButton.isEnabled = canOverwrite
        overwriteButton.toolTip = canOverwrite
            ? "Sovrascrive il file originale"
            : "Formato non sovrascrivibile direttamente — usa Salva copia"

        saveCopyButton.bezelStyle = .rounded
        saveCopyButton.keyEquivalent = "\r"
        saveCopyButton.bezelColor = .controlAccentColor
        saveCopyButton.target = self
        saveCopyButton.action = #selector(tapSaveCopy)

        let buttonsRow = NSStackView(views: [cancelButton, makeFlexibleSpacer(), overwriteButton, saveCopyButton])
        buttonsRow.orientation = .horizontal
        buttonsRow.alignment = .centerY
        buttonsRow.spacing = 8

        let mainStack = NSStackView(views: [
            titleLabel,
            subtitleLabel,
            modeControl,
            dimsRow,
            lockAspectCheckbox,
            presetsRow,
            previewLabel,
            buttonsRow
        ])
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 12
        mainStack.setCustomSpacing(4, after: titleLabel)
        mainStack.setCustomSpacing(14, after: subtitleLabel)
        mainStack.setCustomSpacing(16, after: previewLabel)
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            mainStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            mainStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            mainStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),

            widthField.widthAnchor.constraint(equalToConstant: 78),
            heightField.widthAnchor.constraint(equalToConstant: 78),
            buttonsRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor)
        ])
    }

    private func configureNumericField(_ field: NSTextField, initial: String) {
        field.stringValue = initial
        field.alignment = .right
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        field.delegate = self
    }

    private func makeSpacer(width: CGFloat) -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: width).isActive = true
        return v
    }

    private func makeFlexibleSpacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return v
    }

    // MARK: - Field Synchronization

    private func currentTargetPixels() -> (Int, Int)? {
        guard let rawW = Double(widthField.stringValue.replacingOccurrences(of: ",", with: ".")),
              let rawH = Double(heightField.stringValue.replacingOccurrences(of: ",", with: ".")),
              rawW > 0, rawH > 0 else {
            return nil
        }

        if isPercentMode {
            let pw = Int((Double(originalWidth) * rawW / 100.0).rounded())
            let ph = Int((Double(originalHeight) * rawH / 100.0).rounded())
            return (pw, ph)
        } else {
            return (Int(rawW.rounded()), Int(rawH.rounded()))
        }
    }

    private func updatePreviewAndValidation() {
        guard let (w, h) = currentTargetPixels(),
              w >= 1, h >= 1, w <= maxDimension, h <= maxDimension else {
            previewLabel.stringValue = "Inserisci dimensioni valide (1 – \(maxDimension) px)"
            previewLabel.textColor = .systemRed
            saveCopyButton.isEnabled = false
            overwriteButton.isEnabled = false
            return
        }

        let scalePct = Int(((Double(w) / Double(originalWidth)) * 100.0).rounded())
        if w > originalWidth || h > originalHeight {
            previewLabel.stringValue = "Nuove dimensioni: \(w) × \(h) px (\(scalePct)% — ingrandimento)"
            previewLabel.textColor = .systemOrange
        } else {
            previewLabel.stringValue = "Nuove dimensioni: \(w) × \(h) px (\(scalePct)%)"
            previewLabel.textColor = NSColor(calibratedRed: 0.48, green: 0.80, blue: 1.0, alpha: 1.0)
        }

        saveCopyButton.isEnabled = true
        overwriteButton.isEnabled = canOverwrite
    }

    func controlTextDidChange(_ obj: Notification) {
        guard !isSyncingFields, let field = obj.object as? NSTextField else { return }
        isSyncingFields = true
        defer {
            isSyncingFields = false
            updatePreviewAndValidation()
        }

        guard lockAspectCheckbox.state == .on else { return }
        let valueStr = field.stringValue.replacingOccurrences(of: ",", with: ".")
        guard let val = Double(valueStr), val > 0 else { return }

        if isPercentMode {
            if field === widthField {
                heightField.stringValue = field.stringValue
            } else {
                widthField.stringValue = field.stringValue
            }
        } else {
            if field === widthField {
                let newH = max(1, Int((val / aspectRatio).rounded()))
                heightField.stringValue = "\(newH)"
            } else {
                let newW = max(1, Int((val * aspectRatio).rounded()))
                widthField.stringValue = "\(newW)"
            }
        }
    }

    @objc private func modeChanged() {
        isSyncingFields = true
        defer {
            isSyncingFields = false
            updatePreviewAndValidation()
        }

        if isPercentMode {
            // Convert current pixel fields to percentage
            let pxW = Double(widthField.stringValue) ?? Double(originalWidth)
            let pxH = Double(heightField.stringValue) ?? Double(originalHeight)
            let pctW = max(1, Int((pxW / Double(originalWidth) * 100.0).rounded()))
            let pctH = max(1, Int((pxH / Double(originalHeight) * 100.0).rounded()))
            widthField.stringValue = "\(pctW)"
            heightField.stringValue = "\(pctH)"
            widthUnitLabel.stringValue = "%"
            heightUnitLabel.stringValue = "%"
        } else {
            // Convert current percentage fields to pixels
            let pctW = Double(widthField.stringValue) ?? 100.0
            let pctH = Double(heightField.stringValue) ?? 100.0
            let pxW = max(1, Int((Double(originalWidth) * pctW / 100.0).rounded()))
            let pxH = max(1, Int((Double(originalHeight) * pctH / 100.0).rounded()))
            widthField.stringValue = "\(pxW)"
            heightField.stringValue = "\(pxH)"
            widthUnitLabel.stringValue = "px"
            heightUnitLabel.stringValue = "px"
        }
    }

    @objc private func lockAspectToggled() {
        guard lockAspectCheckbox.state == .on else { return }
        isSyncingFields = true
        defer {
            isSyncingFields = false
            updatePreviewAndValidation()
        }
        if isPercentMode {
            heightField.stringValue = widthField.stringValue
        } else if let w = Double(widthField.stringValue), w > 0 {
            heightField.stringValue = "\(max(1, Int((w / aspectRatio).rounded())))"
        }
    }

    // MARK: - Quick Presets

    private func applyPercentPreset(_ pct: Int) {
        isSyncingFields = true
        defer {
            isSyncingFields = false
            updatePreviewAndValidation()
        }
        if isPercentMode {
            widthField.stringValue = "\(pct)"
            heightField.stringValue = "\(pct)"
        } else {
            let newW = max(1, Int((Double(originalWidth) * Double(pct) / 100.0).rounded()))
            let newH = max(1, Int((Double(originalHeight) * Double(pct) / 100.0).rounded()))
            widthField.stringValue = "\(newW)"
            heightField.stringValue = "\(newH)"
        }
    }

    private func applyMaxWidthPreset(_ maxW: Int) {
        isSyncingFields = true
        defer {
            isSyncingFields = false
            updatePreviewAndValidation()
        }
        let targetW = maxW
        let targetH = max(1, Int((Double(targetW) / aspectRatio).rounded()))
        if isPercentMode {
            modeControl.selectedSegment = 0
            widthUnitLabel.stringValue = "px"
            heightUnitLabel.stringValue = "px"
        }
        widthField.stringValue = "\(targetW)"
        heightField.stringValue = "\(targetH)"
    }

    @objc private func preset50() { applyPercentPreset(50) }
    @objc private func preset75() { applyPercentPreset(75) }
    @objc private func preset1920() { applyMaxWidthPreset(1920) }
    @objc private func preset1280() { applyMaxWidthPreset(1280) }
    @objc private func preset800() { applyMaxWidthPreset(800) }

    // MARK: - Dismissal

    private func finish(with result: ResizeResult?) {
        let cb = completion
        completion = nil
        if let parent = sheetWindow.sheetParent {
            parent.endSheet(sheetWindow)
        } else {
            sheetWindow.orderOut(nil)
        }
        cb?(result)
    }

    @objc private func tapCancel() {
        finish(with: nil)
    }

    @objc private func tapSaveCopy() {
        guard let (w, h) = currentTargetPixels(), w >= 1, h >= 1, w <= maxDimension, h <= maxDimension else { return }
        finish(with: ResizeResult(targetWidth: w, targetHeight: h, mode: .saveCopy))
    }

    @objc private func tapOverwrite() {
        guard canOverwrite, let (w, h) = currentTargetPixels(), w >= 1, h >= 1, w <= maxDimension, h <= maxDimension else { return }
        finish(with: ResizeResult(targetWidth: w, targetHeight: h, mode: .overwrite))
    }
}
