import AppKit

protocol EditSidebarViewDelegate: AnyObject {
    func editSidebar(_ view: EditSidebarView, didUpdateAdjustments adjustments: PhotoAdjustments)
    func editSidebar(_ view: EditSidebarView, didSetComparingOriginal comparing: Bool)
    func editSidebar(_ view: EditSidebarView, didToggleRedEyeTool active: Bool, radius: Double)
    func editSidebarDidTapSave(mode: CropSaveMode)
    func editSidebarDidTapBatchApply(adjustments: PhotoAdjustments, selectedPresetID: UUID?)
    func editSidebarDidRequestClose()
}

/// Hold-to-compare button: sends true on mouseDown and false on mouseUp.
private final class HoldCompareButton: HoverIconButton {
    var onHoldChanged: ((Bool) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        activeAccent = true
        onHoldChanged?(true)
        // Track until mouseUp cleanly
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp {
                break
            }
        }
        activeAccent = false
        onHoldChanged?(false)
    }
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class AdjustmentSliderRow: NSView {
    let slider = NSSlider()
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private let defaultValue: Double
    private let formatter: (Double) -> String
    var onValueChanged: ((Double) -> Void)?

    init(
        title: String,
        min: Double,
        max: Double,
        defaultValue: Double,
        formatter: @escaping (Double) -> String
    ) {
        self.defaultValue = defaultValue
        self.formatter = formatter
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = NSColor(calibratedWhite: 0.84, alpha: 1.0)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        valueLabel.textColor = NSColor(calibratedWhite: 0.62, alpha: 1.0)
        valueLabel.alignment = .right
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        slider.minValue = min
        slider.maxValue = max
        slider.doubleValue = defaultValue
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleLabel)
        addSubview(valueLabel)
        addSubview(slider)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.topAnchor.constraint(equalTo: topAnchor),

            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            valueLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            valueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 6),

            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor),
            slider.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            slider.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        setValue(defaultValue)
        toolTip = "Doppio click per ripristinare \(title)"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setValue(_ val: Double) {
        slider.doubleValue = val
        valueLabel.stringValue = formatter(val)
        let isChanged = abs(val - defaultValue) >= 0.005
        valueLabel.textColor = isChanged
            ? NSColor(calibratedRed: 0.45, green: 0.76, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedWhite: 0.56, alpha: 1.0)
    }

    @objc private func sliderMoved() {
        let v = slider.doubleValue
        setValue(v)
        onValueChanged?(v)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            setValue(defaultValue)
            onValueChanged?(defaultValue)
            return
        }
        super.mouseDown(with: event)
    }
}

final class EditSidebarView: NSView {
    weak var delegate: EditSidebarViewDelegate?

    private(set) var adjustments = PhotoAdjustments()
    private var selectedPresetID: UUID? = nil
    private var canOverwrite: Bool = true
    private(set) var isRedEyeToolActive: Bool = false

    private let backgroundView = NSVisualEffectView()
    private let contentContainer = NSView()
    private let leftBorder = NSView()

    // Header
    private let autoButton = HoverIconButton()
    private let compareButton = HoldCompareButton()
    private let resetButton = HoverIconButton()
    private let closeButton = HoverIconButton()

    // Presets & Batch
    private let presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let savePresetButton = HoverIconButton()
    private let deletePresetButton = HoverIconButton()
    private let batchApplyButton = NSButton(title: "Applica a più foto…", target: nil, action: nil)

    // Scrollable sliders
    private let scrollView = NSScrollView()
    private let docView = FlippedDocumentView()

    private var exposureRow: AdjustmentSliderRow!
    private var brightnessRow: AdjustmentSliderRow!
    private var contrastRow: AdjustmentSliderRow!
    private var highlightsRow: AdjustmentSliderRow!
    private var shadowsRow: AdjustmentSliderRow!

    private var saturationRow: AdjustmentSliderRow!
    private var vibranceRow: AdjustmentSliderRow!
    private var warmthRow: AdjustmentSliderRow!
    private var tintRow: AdjustmentSliderRow!
    private var hueRow: AdjustmentSliderRow!

    private var sharpnessRow: AdjustmentSliderRow!
    private var noiseRow: AdjustmentSliderRow!
    private var vignetteRow: AdjustmentSliderRow!
    private var bwRow: AdjustmentSliderRow!

    // Red-eye controls
    private let autoRedEyeCheckbox = NSButton(checkboxWithTitle: "Auto occhi rossi", target: nil, action: nil)
    private let manualRedEyeButton = NSButton(title: "Clicca sugli occhi", target: nil, action: nil)
    private let clearRedEyeButton = NSButton(title: "Pulisci", target: nil, action: nil)
    private let redEyeRadiusSlider = NSSlider()
    private let redEyeHintLabel = NSTextField(labelWithString: "Attiva e clicca sulle pupille rosse sulla foto")

    // Footer buttons
    private let cancelButton = NSButton(title: "Chiudi", target: nil, action: nil)
    private let overwriteButton = NSButton(title: "Sovrascrivi", target: nil, action: nil)
    private let saveCopyButton = NSButton(title: "Salva copia", target: nil, action: nil)

    private var popupPresetMap: [Int: UUID] = [:]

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
        layer?.masksToBounds = true

        backgroundView.translatesAutoresizingMaskIntoConstraints = false
        backgroundView.material = .hudWindow
        backgroundView.blendingMode = .withinWindow
        backgroundView.state = .active
        backgroundView.appearance = NSAppearance(named: .darkAqua)
        addSubview(backgroundView)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer)

        leftBorder.translatesAutoresizingMaskIntoConstraints = false
        leftBorder.wantsLayer = true
        leftBorder.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
        contentContainer.addSubview(leftBorder)

        // --- Header ---
        let headerView = NSView()
        headerView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(headerView)

        let titleLabel = NSTextField(labelWithString: "Modifica")
        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        configureHeaderIcon(autoButton, symbol: "wand.and.stars", tooltip: "Miglioramento automatico (Auto)", action: #selector(tapAuto))
        configureHeaderIcon(compareButton, symbol: "eye", tooltip: "Tieni premuto per vedere l'originale", action: nil)
        compareButton.onHoldChanged = { [weak self] holding in
            guard let self = self else { return }
            self.delegate?.editSidebar(self, didSetComparingOriginal: holding)
        }
        configureHeaderIcon(resetButton, symbol: "arrow.counterclockwise", tooltip: "Ripristina tutte le regolazioni", action: #selector(tapReset))
        configureHeaderIcon(closeButton, symbol: "xmark", tooltip: "Chiudi pannello modifica (A)", action: #selector(tapClose))

        let headerRight = NSStackView(views: [autoButton, compareButton, resetButton, closeButton])
        headerRight.orientation = .horizontal
        headerRight.spacing = 2
        headerRight.alignment = .centerY
        headerRight.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(titleLabel)
        headerView.addSubview(headerRight)

        let headerDivider = makeHorizontalDivider()
        contentContainer.addSubview(headerDivider)

        // --- Preset & Batch Section ---
        let presetContainer = NSView()
        presetContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(presetContainer)

        let presetTitle = NSTextField(labelWithString: "PRESET")
        presetTitle.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        presetTitle.textColor = NSColor(calibratedWhite: 0.55, alpha: 1.0)
        presetTitle.translatesAutoresizingMaskIntoConstraints = false

        presetPopup.controlSize = .small
        presetPopup.font = NSFont.systemFont(ofSize: 12)
        presetPopup.target = self
        presetPopup.action = #selector(presetSelected)
        presetPopup.translatesAutoresizingMaskIntoConstraints = false
        presetPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configureHeaderIcon(savePresetButton, symbol: "plus.circle", tooltip: "Salva regolazioni correnti come preset", action: #selector(tapSavePreset), size: 26, pointSize: 13)
        configureHeaderIcon(deletePresetButton, symbol: "trash", tooltip: "Elimina preset personalizzato", action: #selector(tapDeletePreset), size: 26, pointSize: 12)
        deletePresetButton.hoverTintColor = .systemRed

        let presetRow = NSStackView(views: [presetPopup, savePresetButton, deletePresetButton])
        presetRow.orientation = .horizontal
        presetRow.spacing = 4
        presetRow.alignment = .centerY
        presetRow.translatesAutoresizingMaskIntoConstraints = false

        batchApplyButton.bezelStyle = .rounded
        batchApplyButton.controlSize = .small
        batchApplyButton.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11.5, weight: .medium))
        batchApplyButton.imagePosition = .imageLeading
        batchApplyButton.target = self
        batchApplyButton.action = #selector(tapBatchApply)
        batchApplyButton.translatesAutoresizingMaskIntoConstraints = false
        batchApplyButton.toolTip = "Applica questo preset o le regolazioni correnti a un blocco di foto (B)"

        presetContainer.addSubview(presetTitle)
        presetContainer.addSubview(presetRow)
        presetContainer.addSubview(batchApplyButton)

        let presetDivider = makeHorizontalDivider()
        contentContainer.addSubview(presetDivider)

        // --- Scrollable Sliders ---
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        contentContainer.addSubview(scrollView)

        docView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = docView

        buildSlidersContent()

        // --- Footer ---
        let footerDivider = makeHorizontalDivider()
        contentContainer.addSubview(footerDivider)

        let footerView = NSView()
        footerView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(footerView)

        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .regular
        cancelButton.target = self
        cancelButton.action = #selector(tapClose)

        overwriteButton.bezelStyle = .rounded
        overwriteButton.controlSize = .regular
        overwriteButton.target = self
        overwriteButton.action = #selector(tapOverwrite)

        saveCopyButton.bezelStyle = .rounded
        saveCopyButton.controlSize = .regular
        saveCopyButton.bezelColor = .controlAccentColor
        saveCopyButton.target = self
        saveCopyButton.action = #selector(tapSaveCopy)

        let footerStack = NSStackView(views: [cancelButton, overwriteButton, saveCopyButton])
        footerStack.orientation = .horizontal
        footerStack.spacing = 6
        footerStack.distribution = .fillProportionally
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(footerStack)

        let leftBorderWidth = leftBorder.widthAnchor.constraint(equalToConstant: 1)
        leftBorderWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            backgroundView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundView.topAnchor.constraint(equalTo: topAnchor),
            backgroundView.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentContainer.widthAnchor.constraint(equalToConstant: 296),

            leftBorder.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            leftBorder.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            leftBorder.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            leftBorderWidth,

            headerView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 14),
            headerView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -10),
            headerView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 10),
            headerView.heightAnchor.constraint(equalToConstant: 30),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            headerRight.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            headerRight.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            headerDivider.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8),

            presetContainer.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 14),
            presetContainer.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -14),
            presetContainer.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 10),

            presetTitle.leadingAnchor.constraint(equalTo: presetContainer.leadingAnchor),
            presetTitle.topAnchor.constraint(equalTo: presetContainer.topAnchor),

            presetRow.leadingAnchor.constraint(equalTo: presetContainer.leadingAnchor),
            presetRow.trailingAnchor.constraint(equalTo: presetContainer.trailingAnchor),
            presetRow.topAnchor.constraint(equalTo: presetTitle.bottomAnchor, constant: 5),

            batchApplyButton.leadingAnchor.constraint(equalTo: presetContainer.leadingAnchor),
            batchApplyButton.trailingAnchor.constraint(equalTo: presetContainer.trailingAnchor),
            batchApplyButton.topAnchor.constraint(equalTo: presetRow.bottomAnchor, constant: 8),
            batchApplyButton.bottomAnchor.constraint(equalTo: presetContainer.bottomAnchor),

            presetDivider.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            presetDivider.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            presetDivider.topAnchor.constraint(equalTo: presetContainer.bottomAnchor, constant: 10),

            footerView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 12),
            footerView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -12),
            footerView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor, constant: -10),
            footerView.heightAnchor.constraint(equalToConstant: 32),

            footerStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            footerStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            footerStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor, constant: -8),

            scrollView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: presetDivider.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor)
        ])

        reloadPresetMenu()
        syncControlsFromAdjustments()
    }

    private func buildSlidersContent() {
        let pctFmt: (Double) -> String = { String(format: "%+.0f", $0 * 100) }
        let ratioFmt: (Double) -> String = { String(format: "%.0f%%", $0 * 100) }
        let evFmt: (Double) -> String = { String(format: "%+.2f", $0) }
        let degFmt: (Double) -> String = { String(format: "%+.0f°", $0) }
        let posFmt: (Double) -> String = { String(format: "%.0f", $0 * 100) }

        exposureRow = AdjustmentSliderRow(title: "Esposizione", min: -2.0, max: 2.0, defaultValue: 0.0, formatter: evFmt)
        exposureRow.onValueChanged = { [weak self] v in self?.mutate { $0.exposure = v } }

        brightnessRow = AdjustmentSliderRow(title: "Luminosità", min: -0.4, max: 0.4, defaultValue: 0.0, formatter: pctFmt)
        brightnessRow.onValueChanged = { [weak self] v in self?.mutate { $0.brightness = v } }

        contrastRow = AdjustmentSliderRow(title: "Contrasto", min: 0.5, max: 1.5, defaultValue: 1.0, formatter: ratioFmt)
        contrastRow.onValueChanged = { [weak self] v in self?.mutate { $0.contrast = v } }

        highlightsRow = AdjustmentSliderRow(title: "Alte luci", min: -1.0, max: 1.0, defaultValue: 0.0, formatter: pctFmt)
        highlightsRow.onValueChanged = { [weak self] v in self?.mutate { $0.highlights = v } }

        shadowsRow = AdjustmentSliderRow(title: "Ombre", min: -1.0, max: 1.0, defaultValue: 0.0, formatter: pctFmt)
        shadowsRow.onValueChanged = { [weak self] v in self?.mutate { $0.shadows = v } }

        saturationRow = AdjustmentSliderRow(title: "Saturazione", min: 0.0, max: 2.0, defaultValue: 1.0, formatter: ratioFmt)
        saturationRow.onValueChanged = { [weak self] v in self?.mutate { $0.saturation = v } }

        vibranceRow = AdjustmentSliderRow(title: "Vividezza", min: -1.0, max: 1.0, defaultValue: 0.0, formatter: pctFmt)
        vibranceRow.onValueChanged = { [weak self] v in self?.mutate { $0.vibrance = v } }

        warmthRow = AdjustmentSliderRow(title: "Calore (Temperatura)", min: -1.0, max: 1.0, defaultValue: 0.0, formatter: pctFmt)
        warmthRow.onValueChanged = { [weak self] v in self?.mutate { $0.warmth = v } }

        tintRow = AdjustmentSliderRow(title: "Tinta", min: -1.0, max: 1.0, defaultValue: 0.0, formatter: pctFmt)
        tintRow.onValueChanged = { [weak self] v in self?.mutate { $0.tint = v } }

        hueRow = AdjustmentSliderRow(title: "Tonalità (Hue)", min: -180.0, max: 180.0, defaultValue: 0.0, formatter: degFmt)
        hueRow.onValueChanged = { [weak self] v in self?.mutate { $0.hue = v } }

        sharpnessRow = AdjustmentSliderRow(title: "Nitidezza", min: 0.0, max: 2.0, defaultValue: 0.0, formatter: posFmt)
        sharpnessRow.onValueChanged = { [weak self] v in self?.mutate { $0.sharpness = v } }

        noiseRow = AdjustmentSliderRow(title: "Riduzione rumore", min: 0.0, max: 1.0, defaultValue: 0.0, formatter: posFmt)
        noiseRow.onValueChanged = { [weak self] v in self?.mutate { $0.noiseReduction = v } }

        vignetteRow = AdjustmentSliderRow(title: "Vignettatura", min: 0.0, max: 2.0, defaultValue: 0.0, formatter: posFmt)
        vignetteRow.onValueChanged = { [weak self] v in self?.mutate { $0.vignette = v } }

        bwRow = AdjustmentSliderRow(title: "Bianco e Nero", min: 0.0, max: 1.0, defaultValue: 0.0, formatter: posFmt)
        bwRow.onValueChanged = { [weak self] v in self?.mutate { $0.blackAndWhite = v } }

        // Red-Eye Section
        autoRedEyeCheckbox.font = NSFont.systemFont(ofSize: 12)
        autoRedEyeCheckbox.target = self
        autoRedEyeCheckbox.action = #selector(toggleAutoRedEye)

        manualRedEyeButton.bezelStyle = .rounded
        manualRedEyeButton.controlSize = .small
        manualRedEyeButton.setButtonType(.pushOnPushOff)
        manualRedEyeButton.image = NSImage(systemSymbolName: "eye.trianglebadge.exclamationmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        manualRedEyeButton.imagePosition = .imageLeading
        manualRedEyeButton.target = self
        manualRedEyeButton.action = #selector(toggleManualRedEye)

        clearRedEyeButton.bezelStyle = .rounded
        clearRedEyeButton.controlSize = .small
        clearRedEyeButton.target = self
        clearRedEyeButton.action = #selector(clearManualRedEye)
        clearRedEyeButton.isEnabled = false

        let redEyeBtnRow = NSStackView(views: [manualRedEyeButton, clearRedEyeButton])
        redEyeBtnRow.orientation = .horizontal
        redEyeBtnRow.spacing = 6

        let radiusLabel = NSTextField(labelWithString: "Raggio pennello:")
        radiusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        radiusLabel.textColor = NSColor(calibratedWhite: 0.65, alpha: 1.0)

        redEyeRadiusSlider.minValue = 0.01
        redEyeRadiusSlider.maxValue = 0.08
        redEyeRadiusSlider.doubleValue = 0.025
        redEyeRadiusSlider.controlSize = .small
        redEyeRadiusSlider.target = self
        redEyeRadiusSlider.action = #selector(redEyeRadiusChanged)

        let radiusRow = NSStackView(views: [radiusLabel, redEyeRadiusSlider])
        radiusRow.orientation = .horizontal
        radiusRow.spacing = 6
        radiusRow.alignment = .centerY

        redEyeHintLabel.font = NSFont.systemFont(ofSize: 10.5)
        redEyeHintLabel.textColor = NSColor(calibratedWhite: 0.55, alpha: 1.0)
        redEyeHintLabel.lineBreakMode = .byWordWrapping
        redEyeHintLabel.maximumNumberOfLines = 2

        let stack = NSStackView(views: [
            makeSectionHeader("LUCE"),
            exposureRow, brightnessRow, contrastRow, highlightsRow, shadowsRow,
            makeSectionSpacer(),
            makeSectionHeader("COLORE"),
            saturationRow, vibranceRow, warmthRow, tintRow, hueRow,
            makeSectionSpacer(),
            makeSectionHeader("DETTAGLI E STILE"),
            sharpnessRow, noiseRow, vignetteRow, bwRow,
            makeSectionSpacer(),
            makeSectionHeader("OCCHI ROSSI"),
            autoRedEyeCheckbox,
            redEyeBtnRow,
            radiusRow,
            redEyeHintLabel
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: docView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -16),

            exposureRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            brightnessRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            contrastRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            highlightsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            shadowsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            saturationRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            vibranceRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            warmthRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tintRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            hueRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            sharpnessRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            noiseRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            vignetteRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            bwRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            radiusRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            redEyeHintLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    private func configureHeaderIcon(
        _ btn: HoverIconButton,
        symbol: String,
        tooltip: String,
        action: Selector?,
        size: CGFloat = 28,
        pointSize: CGFloat = 13.5
    ) {
        btn.translatesAutoresizingMaskIntoConstraints = false
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?.withSymbolConfiguration(config)
        btn.toolTip = tooltip
        if let action = action {
            btn.target = self
            btn.action = action
        }
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: size),
            btn.heightAnchor.constraint(equalToConstant: size)
        ])
        btn.updateAppearance()
    }

    private func makeHorizontalDivider() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.10).cgColor
        let h = v.heightAnchor.constraint(equalToConstant: 1)
        h.priority = .defaultHigh
        h.isActive = true
        return v
    }

    private func makeSectionHeader(_ title: String) -> NSTextField {
        let lbl = NSTextField(labelWithString: title)
        lbl.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        lbl.textColor = NSColor(calibratedWhite: 0.52, alpha: 1.0)
        return lbl
    }

    private func makeSectionSpacer() -> NSView {
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 4).isActive = true
        return v
    }

    // MARK: - Public API

    func configure(adjustments: PhotoAdjustments, canOverwrite: Bool) {
        self.adjustments = adjustments
        self.canOverwrite = canOverwrite
        self.selectedPresetID = nil
        deactivateRedEyeTool()
        reloadPresetMenu()
        syncControlsFromAdjustments()
    }

    func appendManualRedEyePoint(_ point: RedEyePoint) {
        adjustments.manualRedEyePoints.append(point)
        syncControlsFromAdjustments()
        delegate?.editSidebar(self, didUpdateAdjustments: adjustments)
    }

    func deactivateRedEyeTool() {
        if isRedEyeToolActive {
            isRedEyeToolActive = false
            manualRedEyeButton.state = .off
            delegate?.editSidebar(self, didToggleRedEyeTool: false, radius: redEyeRadiusSlider.doubleValue)
        }
    }

    // MARK: - State Sync

    private func mutate(_ block: (inout PhotoAdjustments) -> Void) {
        block(&adjustments)
        selectedPresetID = nil
        presetPopup.selectItem(at: 0)
        updateDeletePresetButton()
        updateActionButtons()
        delegate?.editSidebar(self, didUpdateAdjustments: adjustments)
    }

    private func syncControlsFromAdjustments() {
        exposureRow.setValue(adjustments.exposure)
        brightnessRow.setValue(adjustments.brightness)
        contrastRow.setValue(adjustments.contrast)
        highlightsRow.setValue(adjustments.highlights)
        shadowsRow.setValue(adjustments.shadows)

        saturationRow.setValue(adjustments.saturation)
        vibranceRow.setValue(adjustments.vibrance)
        warmthRow.setValue(adjustments.warmth)
        tintRow.setValue(adjustments.tint)
        hueRow.setValue(adjustments.hue)

        sharpnessRow.setValue(adjustments.sharpness)
        noiseRow.setValue(adjustments.noiseReduction)
        vignetteRow.setValue(adjustments.vignette)
        bwRow.setValue(adjustments.blackAndWhite)

        autoButton.activeAccent = adjustments.autoEnhance
        autoRedEyeCheckbox.state = adjustments.autoRedEye ? .on : .off

        let count = adjustments.manualRedEyePoints.count
        clearRedEyeButton.title = count > 0 ? "Pulisci (\(count))" : "Pulisci"
        clearRedEyeButton.isEnabled = count > 0

        updateDeletePresetButton()
        updateActionButtons()
    }

    private func updateActionButtons() {
        let modified = !adjustments.isIdentity
        resetButton.isEnabled = modified
        compareButton.isEnabled = modified
        saveCopyButton.isEnabled = modified
        overwriteButton.isEnabled = modified && canOverwrite
        overwriteButton.toolTip = canOverwrite
            ? "Sovrascrive il file originale"
            : "Questo formato non supporta la sovrascrittura diretta — usa Salva copia"
        savePresetButton.isEnabled = !adjustments.forPreset().isIdentity
    }

    private func updateDeletePresetButton() {
        if let id = selectedPresetID,
           PresetStore.shared.userPresets.contains(where: { $0.id == id }) {
            deletePresetButton.isEnabled = true
        } else {
            deletePresetButton.isEnabled = false
        }
    }

    func reloadPresetMenu() {
        presetPopup.removeAllItems()
        popupPresetMap.removeAll()

        presetPopup.addItem(withTitle: "Seleziona preset…")

        let user = PresetStore.shared.userPresets
        if !user.isEmpty {
            presetPopup.menu?.addItem(.separator())
            let hdr = NSMenuItem(title: "I tuoi preset", action: nil, keyEquivalent: "")
            hdr.isEnabled = false
            presetPopup.menu?.addItem(hdr)
            for p in user {
                let idx = presetPopup.numberOfItems
                presetPopup.addItem(withTitle: p.name)
                popupPresetMap[idx] = p.id
            }
        }

        presetPopup.menu?.addItem(.separator())
        let builtHdr = NSMenuItem(title: "Predefiniti", action: nil, keyEquivalent: "")
        builtHdr.isEnabled = false
        presetPopup.menu?.addItem(builtHdr)
        for p in PresetStore.shared.builtInPresets {
            let idx = presetPopup.numberOfItems
            presetPopup.addItem(withTitle: p.name)
            popupPresetMap[idx] = p.id
        }

        if let selID = selectedPresetID,
           let itemIdx = popupPresetMap.first(where: { $0.value == selID })?.key {
            presetPopup.selectItem(at: itemIdx)
        } else {
            presetPopup.selectItem(at: 0)
        }
        updateDeletePresetButton()
    }

    // MARK: - Actions

    @objc private func tapAuto() {
        mutate { $0.autoEnhance.toggle() }
        autoButton.activeAccent = adjustments.autoEnhance
    }

    @objc private func tapReset() {
        adjustments = PhotoAdjustments()
        selectedPresetID = nil
        presetPopup.selectItem(at: 0)
        deactivateRedEyeTool()
        syncControlsFromAdjustments()
        delegate?.editSidebar(self, didUpdateAdjustments: adjustments)
    }

    @objc private func tapClose() {
        deactivateRedEyeTool()
        delegate?.editSidebarDidRequestClose()
    }

    @objc private func presetSelected() {
        let idx = presetPopup.indexOfSelectedItem
        guard let id = popupPresetMap[idx],
              let preset = PresetStore.shared.allPresets.first(where: { $0.id == id }) else {
            selectedPresetID = nil
            updateDeletePresetButton()
            return
        }

        let existingRedEye = adjustments.manualRedEyePoints
        adjustments = preset.adjustments
        adjustments.manualRedEyePoints = existingRedEye
        selectedPresetID = preset.id
        syncControlsFromAdjustments()
        delegate?.editSidebar(self, didUpdateAdjustments: adjustments)
    }

    @objc private func tapSavePreset() {
        guard !adjustments.forPreset().isIdentity else { return }

        let alert = NSAlert()
        alert.messageText = "Salva preset personalizzato"
        alert.informativeText = "Dai un nome a questo set di regolazioni per riapplicarlo rapidamente anche a blocchi di foto."
        alert.addButton(withTitle: "Salva")
        alert.addButton(withTitle: "Annulla")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        input.placeholderString = "Es. Tramonto caldo, Ritratti…"
        if let selID = selectedPresetID,
           let currentUser = PresetStore.shared.userPresets.first(where: { $0.id == selID }) {
            input.stringValue = currentUser.name
        }
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let saved = PresetStore.shared.savePreset(name: name, adjustments: adjustments)
            selectedPresetID = saved.id
            reloadPresetMenu()
        }
    }

    @objc private func tapDeletePreset() {
        guard let id = selectedPresetID,
              let preset = PresetStore.shared.userPresets.first(where: { $0.id == id }) else {
            return
        }
        let alert = NSAlert()
        alert.messageText = "Eliminare il preset \"\(preset.name)\"?"
        alert.informativeText = "Questa azione rimuove solo il preset salvato, non modifica alcuna foto."
        alert.addButton(withTitle: "Elimina")
        alert.addButton(withTitle: "Annulla")
        if alert.runModal() == .alertFirstButtonReturn {
            PresetStore.shared.deletePreset(id: id)
            selectedPresetID = nil
            reloadPresetMenu()
        }
    }

    @objc private func tapBatchApply() {
        deactivateRedEyeTool()
        delegate?.editSidebarDidTapBatchApply(adjustments: adjustments.forPreset(), selectedPresetID: selectedPresetID)
    }

    @objc private func toggleAutoRedEye() {
        let on = (autoRedEyeCheckbox.state == .on)
        mutate { $0.autoRedEye = on }
    }

    @objc private func toggleManualRedEye() {
        isRedEyeToolActive = (manualRedEyeButton.state == .on)
        redEyeHintLabel.textColor = isRedEyeToolActive
            ? NSColor(calibratedRed: 0.45, green: 0.78, blue: 1.0, alpha: 1.0)
            : NSColor(calibratedWhite: 0.55, alpha: 1.0)
        redEyeHintLabel.stringValue = isRedEyeToolActive
            ? "Modalità attiva: clicca sulle pupille rosse sulla foto"
            : "Attiva e clicca sulle pupille rosse sulla foto"
        delegate?.editSidebar(self, didToggleRedEyeTool: isRedEyeToolActive, radius: redEyeRadiusSlider.doubleValue)
    }

    @objc private func redEyeRadiusChanged() {
        if isRedEyeToolActive {
            delegate?.editSidebar(self, didToggleRedEyeTool: true, radius: redEyeRadiusSlider.doubleValue)
        }
    }

    @objc private func clearManualRedEye() {
        adjustments.manualRedEyePoints.removeAll()
        syncControlsFromAdjustments()
        delegate?.editSidebar(self, didUpdateAdjustments: adjustments)
    }

    @objc private func tapOverwrite() {
        deactivateRedEyeTool()
        delegate?.editSidebarDidTapSave(mode: .overwrite)
    }

    @objc private func tapSaveCopy() {
        deactivateRedEyeTool()
        delegate?.editSidebarDidTapSave(mode: .saveCopy)
    }
}
