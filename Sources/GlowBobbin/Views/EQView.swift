import AppKit

/// The classic equalizer window: preamp + 10 band sliders that shape playback
/// through the audio engine's `AVAudioUnitEQ`, plus the ON toggle. Sliders are
/// drawn with the skin's colored level tracks and can be dragged; AUTO and
/// PRESETS are cosmetic.
final class EQView: SkinDragView {
    weak var skin: Skin?
    weak var controller: PlayerController?

    /// Called when the equalizer window's close button is pressed.
    var onClose: (() -> Void)?

    /// Collapsed window-shade mode.
    var shaded = false

    override var isShadedForCursor: Bool { shaded }

    private enum Target: Equatable { case preamp, band(Int) }
    private var activeSlider: Target?

    private let gainRange: Double = 12   // ±12 dB

    override func draw(_ dirtyRect: NSRect) {
        guard let skin, let controller else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        clipToRegion()
        let active = window?.isKeyWindow ?? true

        if shaded {
            skin.image(.eqTitlebar(active: active))?
                .draw(in: CGRect(x: 0, y: 0, width: Layout.eqSize.width, height: Layout.shadeHeight))
            skin.image(.shadeRestore(pressed: false))?.draw(in: Layout.shadeRestoreButton)
            skin.image(.buttonClose(pressed: false))?.draw(in: Layout.shadeCloseButton)
            return
        }

        skin.image(.eqMain)?.draw(in: CGRect(origin: .zero, size: Layout.eqSize))
        skin.image(.eqTitlebar(active: active))?.draw(in: Layout.eqTitlebar)
        skin.image(.buttonClose(pressed: false))?.draw(in: Layout.eqCloseButton)

        // ON / AUTO / PRESETS (real skins only; default skin bakes these in).
        skin.image(.eqOnButton(on: controller.eqEnabled))?.draw(in: Layout.eqOnButton)
        skin.image(.eqAutoButton(on: controller.autoEnabled))?.draw(in: Layout.eqAutoButton)
        skin.image(.eqPresetsButton)?.draw(in: Layout.eqPresetsButton)

        drawGraph(controller)

        drawBand(skin, x: Layout.eqPreampX, gain: controller.preamp)
        for (i, x) in Layout.eqBandX.enumerated() {
            drawBand(skin, x: x, gain: controller.bandGains[i])
        }
    }

    // MARK: Band rendering

    private func drawBand(_ skin: Skin, x: CGFloat, gain: Double) {
        let bg = Layout.eqBandBackgroundSize
        let frame = Int((normalized(gain) * 27).rounded())
        skin.image(.eqSliderTrack(frame: frame))?
            .draw(in: CGRect(x: x, y: Layout.eqBandTop, width: bg.width, height: bg.height))

        let thumb = Layout.eqThumbSize
        let thumbX = x + (bg.width - thumb.width) / 2
        skin.image(.eqThumb(pressed: false))?
            .draw(in: CGRect(x: thumbX, y: thumbY(for: gain), width: thumb.width, height: thumb.height))
    }

    /// EQ response curve across the small graph area. Ported from Webamp
    /// (`EqualizerWindow/EqGraph.tsx`): a natural cubic spline through the 10
    /// band points, drawn one pixel-column at a time and colored by the pixel's
    /// vertical position using the skin's 19-color line palette, plus the
    /// horizontal preamp reference line.
    private func drawGraph(_ controller: PlayerController) {
        guard let skin else { return }
        let colors = skin.eqLineColors
        guard colors.count == EQGraphColors.count else { return }
        let gains = controller.bandGains
        guard gains.count > 1 else { return }

        // Webamp: graph canvas is 113x19 at (86, 17); the curve spans 10 bands
        // 12px apart with a 2px left pad. y=0 is the top (+12 dB).
        let origin = CGPoint(x: 86, y: 17)
        let graphHeight = 19
        let maxRow = graphHeight - 1            // 18
        let paddingLeft = 2
        let bandSpacing = 12

        // Skins ship their own artwork for the curve panel (a grid, a logo
        // slice, ...). Without this the curve is drawn straight onto the window
        // background and the EQ looks unskinned.
        skin.image(.eqGraphBackground)?
            .draw(in: CGRect(x: origin.x, y: origin.y, width: 113, height: CGFloat(graphHeight)))

        func row(forGain g: Double) -> Int {
            // percent = (100 - value)/100 = 1 - normalized(gain); 0 dB -> mid.
            let percent = 1 - Double(normalized(g))
            return Int((percent * Double(maxRow)).rounded())
        }

        // Preamp reference line (drawn first, under the curve).
        let preampRow = min(maxRow, max(0, row(forGain: controller.preamp)))
        skin.eqPreampLineColor.setFill()
        NSRect(x: origin.x + CGFloat(paddingLeft), y: origin.y + CGFloat(preampRow),
               width: CGFloat((gains.count - 1) * bandSpacing) + 1, height: 1).fill()

        let xs = (0..<gains.count).map { Double($0 * bandSpacing) }
        let ys = gains.map { Double(row(forGain: $0)) }
        let allYs = EQSpline.interpolate(xs: xs, ys: ys)
        guard let maxX = xs.last.map({ Int($0) }), allYs.count > maxX else { return }

        var lastY = Int(ys[0])
        for x in 0...maxX {
            let y = min(maxRow, max(0, Int(allYs[x].rounded())))
            let yTop = min(y, lastY)
            let height = 1 + abs(lastY - y)
            for yy in yTop..<(yTop + height) {
                let r = min(maxRow, max(0, yy))
                // colors[0] = bottom (−12 dB) … [18] = top (+12 dB); graph row 0
                // is the top, so invert.
                colors[maxRow - r].setFill()
                NSRect(x: origin.x + CGFloat(paddingLeft + x), y: origin.y + CGFloat(yy),
                       width: 1, height: 1).fill()
            }
            lastY = y
        }
    }

    // MARK: Gain <-> geometry

    /// 0 (bottom / -12 dB) ... 1 (top / +12 dB).
    private func normalized(_ gain: Double) -> CGFloat {
        CGFloat((gain + gainRange) / (gainRange * 2))
    }

    private func thumbY(for gain: Double) -> CGFloat {
        let travel = Layout.eqBandBackgroundSize.height - Layout.eqThumbSize.height
        return Layout.eqBandTop + (1 - normalized(gain)) * travel
    }

    private func gain(forMouseY y: CGFloat) -> Double {
        let travel = Layout.eqBandBackgroundSize.height - Layout.eqThumbSize.height
        let top = Layout.eqBandTop + Layout.eqThumbSize.height / 2
        var v01 = 1 - (y - top) / travel
        v01 = max(0, min(1, v01))
        return Double(v01) * gainRange * 2 - gainRange
    }

    // MARK: Hit testing

    private func bandTarget(at p: CGPoint) -> Target? {
        guard p.y >= Layout.eqBandTop, p.y <= Layout.eqBandTop + Layout.eqBandBackgroundSize.height else { return nil }
        let w = Layout.eqBandBackgroundSize.width
        if p.x >= Layout.eqPreampX && p.x <= Layout.eqPreampX + w { return .preamp }
        for (i, x) in Layout.eqBandX.enumerated() where p.x >= x && p.x <= x + w {
            return .band(i)
        }
        return nil
    }

    override func isDraggable(at point: CGPoint) -> Bool {
        if shaded {
            if Layout.shadeRestoreButton.contains(point) { return false }
            if Layout.shadeCloseButton.contains(point) { return false }
            return true
        }
        if Layout.eqCloseButton.contains(point) { return false }
        if Layout.eqOnButton.contains(point) { return false }
        if Layout.eqAutoButton.contains(point) { return false }
        if Layout.eqPresetsButton.contains(point) { return false }
        if bandTarget(at: point) != nil { return false }
        return true
    }

    override func shadeToggleRegion() -> CGRect {
        shaded ? CGRect(x: 0, y: 0, width: 254, height: Layout.shadeHeight)
               : Layout.eqTitlebar
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if handleShadeDoubleClick(event) { return }
        let p = convert(event.locationInWindow, from: nil)

        if shaded {
            if Layout.shadeRestoreButton.contains(p) { onToggleShade?(); return }
            if Layout.shadeCloseButton.contains(p) { onClose?(); return }
            super.mouseDown(with: event)   // window drag
            return
        }

        if Layout.eqCloseButton.contains(p) { onClose?(); return }
        if Layout.eqOnButton.contains(p) { controller?.toggleEQ(); return }
        if Layout.eqAutoButton.contains(p) { controller?.toggleAuto(); return }
        if Layout.eqPresetsButton.contains(p) { showPresetsMenu(); return }

        if let target = bandTarget(at: p) {
            // The preamp is auto-managed while AUTO is on.
            if target == .preamp && controller?.autoEnabled == true { return }
            activeSlider = target
            applyGain(target, at: p)
            return
        }
        super.mouseDown(with: event)   // window drag
    }

    override func mouseDragged(with event: NSEvent) {
        if let target = activeSlider {
            applyGain(target, at: convert(event.locationInWindow, from: nil))
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if activeSlider != nil { activeSlider = nil; return }
        super.mouseUp(with: event)
    }

    private func applyGain(_ target: Target, at p: CGPoint) {
        let dB = gain(forMouseY: p.y)
        switch target {
        case .preamp: controller?.setPreamp(dB: dB)
        case .band(let i): controller?.setBandGain(i, dB: dB)
        }
        needsDisplay = true
    }

    // MARK: Presets menu

    private func showPresetsMenu() {
        guard let controller else { return }
        let menu = NSMenu()

        for preset in controller.builtInPresets {
            menu.addItem(presetItem(preset))
        }

        let userPresets = controller.userPresets
        if !userPresets.isEmpty {
            menu.addItem(.separator())
            for preset in userPresets { menu.addItem(presetItem(preset)) }

            let deleteItem = NSMenuItem(title: "Delete Preset", action: nil, keyEquivalent: "")
            let deleteMenu = NSMenu()
            for preset in userPresets {
                let item = NSMenuItem(title: preset.name, action: #selector(menuDeletePreset(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.name
                deleteMenu.addItem(item)
            }
            deleteItem.submenu = deleteMenu
            menu.addItem(deleteItem)
        }

        menu.addItem(.separator())
        let save = NSMenuItem(title: "Save Preset\u{2026}", action: #selector(menuSavePreset), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        let reset = NSMenuItem(title: "Reset to Flat", action: #selector(menuResetEQ), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)

        let origin = NSPoint(x: Layout.eqPresetsButton.minX, y: Layout.eqPresetsButton.maxY + 2)
        menu.popUp(positioning: nil, at: origin, in: self)
    }

    private func presetItem(_ preset: EQPreset) -> NSMenuItem {
        let item = NSMenuItem(title: preset.name, action: #selector(menuApplyPreset(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = preset.bands
        return item
    }

    @objc private func menuApplyPreset(_ sender: NSMenuItem) {
        guard let bands = sender.representedObject as? [Double] else { return }
        controller?.applyPreset(EQPreset(name: sender.title, bands: bands))
        needsDisplay = true
    }

    @objc private func menuDeletePreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        controller?.deleteUserPreset(named: name)
    }

    @objc private func menuSavePreset() {
        guard let controller else { return }
        let alert = NSAlert()
        alert.messageText = "Save EQ Preset"
        alert.informativeText = "Name this preset:"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            controller.saveUserPreset(named: field.stringValue)
        }
    }

    @objc private func menuResetEQ() {
        controller?.resetEQ()
        needsDisplay = true
    }
}
