import AppKit

/// The classic 275x116 main player window: title bar, LCD time/marquee,
/// transport buttons, seek + volume sliders, and shuffle/repeat toggles.
final class MainPlayerView: SkinDragView {
    weak var skin: Skin?
    weak var controller: PlayerController?

    /// Called when the eject (open files) button is pressed.
    var onEject: (() -> Void)?
    /// Called when the minimize button is pressed.
    var onMinimize: (() -> Void)?
    /// Toggle the equalizer / playlist windows; providers report visibility.
    var onToggleEqualizer: (() -> Void)?
    var onTogglePlaylist: (() -> Void)?
    var isEqualizerVisible: (() -> Bool)?
    var isPlaylistVisible: (() -> Bool)?
    var onCycleVisualization: (() -> Void)?
    var makeContextMenu: (() -> NSMenu)?
    var makeVisualizationMenu: (() -> NSMenu)?
    var onToggleAlwaysOnTop: (() -> Void)?
    var isAlwaysOnTop: (() -> Bool)?
    var onToggleDoubleSize: (() -> Void)?
    var isDoubleSize: (() -> Bool)?
    var onShowTrackInfo: (() -> Void)?

    var timeDisplayMode = TimeDisplayStore.load() {
        didSet { needsDisplay = true }
    }

    /// Collapsed window-shade mode.
    var shaded = false

    override var isShadedForCursor: Bool { shaded }

    private enum Hit {
        case close, minimize, shade
        case prev, play, pause, stop, next, eject
        case shuffle, repeatButton, eqToggle, plToggle
        case posbar, volume, balance, timeDisplay, visualizer
        case shadeRestore, shadeClose, shadeMinimize, shadePos
        case clutterOptions, clutterAlwaysOnTop, clutterFileInfo, clutterDoubleSize, clutterVisualization
    }

    private var pressedButton: Hit?
    private var activeSlider: Hit?
    private var marqueeOffset: CGFloat = 0
    private var marqueeTimer: Timer?
    private var visTimer: Timer?
    private var sliderMessage: String?

    private let titleRegion = CGRect(x: 111, y: 26, width: 152, height: 9)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        startMarquee()
        startVisualizer()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unused") }

    deinit { marqueeTimer?.invalidate(); visTimer?.invalidate() }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let skin, let controller else { return }
        NSGraphicsContext.current?.imageInterpolation = .none
        clipToRegion()
        func drawImage(_ id: SpriteID, _ rect: CGRect) { skin.image(id)?.draw(in: rect) }

        if shaded {
            drawShade(skin, controller)
            return
        }

        drawImage(.main, CGRect(origin: .zero, size: Layout.mainSize))
        let active = window?.isKeyWindow ?? true
        drawImage(.titlebar(active: active), Layout.titlebar)
        drawImage(.buttonClose(pressed: pressedButton == .close), Layout.closeButton)
        drawImage(.buttonShade(pressed: pressedButton == .shade), Layout.shadeButton)
        drawImage(.buttonMinimize(pressed: pressedButton == .minimize), Layout.minimizeButton)
        drawImage(.clutterBackground, Layout.clutterBar)
        if isAlwaysOnTop?() == true || pressedButton == .clutterAlwaysOnTop {
            drawImage(.clutterSelected(.alwaysOnTop), Layout.clutterButton(.alwaysOnTop))
        }
        if pressedButton == .clutterOptions {
            drawImage(.clutterSelected(.options), Layout.clutterButton(.options))
        }
        if pressedButton == .clutterFileInfo {
            drawImage(.clutterSelected(.fileInfo), Layout.clutterButton(.fileInfo))
        }
        if isDoubleSize?() == true || pressedButton == .clutterDoubleSize {
            drawImage(.clutterSelected(.doubleSize), Layout.clutterButton(.doubleSize))
        }
        if pressedButton == .clutterVisualization {
            drawImage(.clutterSelected(.visualization), Layout.clutterButton(.visualization))
        }

        let statusID: SpriteID = controller.isPlaying ? .statusPlay
            : (controller.currentTime > 0 ? .statusPause : .statusStop)
        drawImage(statusID, Layout.statusIndicator)

        drawTime(skin)
        drawTitle(skin, controller)
        drawVisualizer(skin, controller)
        drawInfo(skin, controller)

        drawImage(.stereo(active: controller.hasTrack), Layout.stereo)
        drawImage(.mono(active: false), Layout.mono)

        // Volume / balance slider tracks (real skins vend value-based frames;
        // the default skin bakes the troughs into its background).
        let volumeFrame = Int((CGFloat(controller.volume) * 27).rounded())
        skin.image(.volumeBackground(frame: volumeFrame))?.draw(in: Layout.volumeBar)
        let balanceFrame = Int((abs(controller.balance) * 27).rounded())
        skin.image(.balanceBackground(frame: balanceFrame))?.draw(in: Layout.balanceBar)

        drawImage(.volumeThumb(pressed: activeSlider == .volume), volumeThumbRect())
        drawImage(.balanceThumb(pressed: activeSlider == .balance), balanceThumbRect())
        // Many classic main.bmp backgrounds include a thumb parked at zero.
        // Cover it with the skin's posbar track before drawing the live thumb.
        drawImage(.posbarBackground, Layout.posBar)
        drawImage(.posbarThumb(pressed: activeSlider == .posbar), posThumbRect())

        drawImage(.prev(pressed: pressedButton == .prev), Layout.prevButton)
        drawImage(.play(pressed: pressedButton == .play), Layout.playButton)
        drawImage(.pause(pressed: pressedButton == .pause), Layout.pauseButton)
        drawImage(.stop(pressed: pressedButton == .stop), Layout.stopButton)
        drawImage(.next(pressed: pressedButton == .next), Layout.nextButton)
        drawImage(.eject(pressed: pressedButton == .eject), Layout.ejectButton)

        drawImage(.shuffle(on: controller.shuffle, pressed: pressedButton == .shuffle), Layout.shuffleButton)
        drawImage(.repeatButton(on: controller.repeatAll, pressed: pressedButton == .repeatButton), Layout.repeatButton)

        let eqOn = isEqualizerVisible?() ?? false
        let plOn = isPlaylistVisible?() ?? false
        drawImage(.eqToggle(on: eqOn, pressed: pressedButton == .eqToggle), Layout.eqToggleButton)
        drawImage(.playlistToggle(on: plOn, pressed: pressedButton == .plToggle), Layout.playlistToggleButton)
    }

    /// kbps / kHz readout for the current track, drawn in the small LCD font.
    private func drawInfo(_ skin: Skin, _ controller: PlayerController) {
        guard controller.hasTrack else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        if controller.bitrateKbps > 0 {
            drawSmallNumber(skin, controller.bitrateKbps, at: Layout.kbps)
        }
        if controller.sampleRateKHz > 0 {
            drawSmallNumber(skin, controller.sampleRateKHz, at: Layout.khz)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Shade (collapsed) rendering

    private func drawShade(_ skin: Skin, _ controller: PlayerController) {
        let active = window?.isKeyWindow ?? true
        skin.image(.mainShadeBackground(active: active))?
            .draw(in: CGRect(x: 0, y: 0, width: Layout.mainSize.width, height: Layout.shadeHeight))

        // Scrolling title.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        let title = skin.renderLCDText(controller.displayTitle)
        NSBezierPath(rect: Layout.mainShadeTitle).setClip()
        let th = title.size.height
        let ty = Layout.mainShadeTitle.minY + (Layout.mainShadeTitle.height - th) / 2
        if title.size.width <= Layout.mainShadeTitle.width {
            title.draw(in: CGRect(x: Layout.mainShadeTitle.minX, y: ty, width: title.size.width, height: th))
        } else {
            let span = title.size.width + 24
            var x = Layout.mainShadeTitle.minX - marqueeOffset.truncatingRemainder(dividingBy: span)
            while x < Layout.mainShadeTitle.maxX {
                title.draw(in: CGRect(x: x, y: ty, width: title.size.width, height: th))
                x += span
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        // Time.
        let timeString = timeDisplayMode.text(elapsed: controller.currentTime, duration: controller.duration)
        let timeImage = skin.renderLCDText(timeString)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        let tih = timeImage.size.height
        timeImage.draw(in: CGRect(x: Layout.mainShadeTime.minX,
                                  y: Layout.mainShadeTime.minY + (Layout.mainShadeTime.height - tih) / 2,
                                  width: min(timeImage.size.width, Layout.mainShadeTime.width), height: tih))
        NSGraphicsContext.restoreGraphicsState()

        // Mini seek (drawn simply so every skin gets a usable, crisp handle).
        let bar = Layout.mainShadePosBar
        NSColor(white: 0.05, alpha: 1).setFill()
        NSRect(x: bar.minX, y: bar.midY - 1, width: bar.width, height: 2).fill()
        let frac = CGFloat(controller.seekFraction)
        let thumbW: CGFloat = 7
        let thumbX = bar.minX + frac * (bar.width - thumbW)
        skin.image(.volumeThumb(pressed: activeSlider == .shadePos))?
            .draw(in: CGRect(x: thumbX, y: bar.midY - 3.5, width: thumbW, height: 7))
        if skin.image(.volumeThumb(pressed: false)) == nil {
            NSColor(white: 0.8, alpha: 1).setFill()
            NSRect(x: thumbX, y: bar.midY - 3.5, width: thumbW, height: 7).fill()
        }

        // Buttons.
        skin.image(.buttonMinimize(pressed: pressedButton == .shadeMinimize))?.draw(in: Layout.shadeMinimizeButton)
        skin.image(.shadeRestore(pressed: pressedButton == .shadeRestore))?.draw(in: Layout.shadeRestoreButton)
        skin.image(.buttonClose(pressed: pressedButton == .shadeClose))?.draw(in: Layout.shadeCloseButton)
    }

    private func drawSmallNumber(_ skin: Skin, _ value: Int, at rect: CGRect) {
        let image = skin.renderLCDText(String(value))
        let w = min(image.size.width, rect.width)
        image.draw(in: CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height))
    }

    private func drawTime(_ skin: Skin) {
        let elapsed = controller?.currentTime ?? 0
        let duration = controller?.duration ?? 0
        let t = min(99 * 60 + 59, timeDisplayMode.seconds(elapsed: elapsed, duration: duration))
        let mm = t / 60, ss = t % 60
        let digits = [mm / 10, mm % 10, ss / 10, ss % 10]
        for (i, value) in digits.enumerated() {
            let rect = CGRect(x: Layout.digitX[i], y: Layout.digitY,
                              width: Layout.digitSize.width, height: Layout.digitSize.height)
            skin.image(.digit(value))?.draw(in: rect)
        }
        if timeDisplayMode == .remaining, duration > 0, let minus = skin.image(.digitMinus) {
            let size = minus.size
            minus.draw(in: CGRect(x: 36 + (9 - size.width) / 2,
                                  y: Layout.digitY + (Layout.digitSize.height - size.height) / 2,
                                  width: size.width, height: size.height))
        }
    }

    /// Classic spectrum analyzer: log-spaced bars colored by the skin palette
    /// (`viscolor.txt`), bottom-to-top, with a bright peak cap per bar.
    private func drawVisualizer(_ skin: Skin, _ controller: PlayerController) {
        let area = Layout.visArea
        let colors = skin.visualizerColors
        guard colors.count >= 24 else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: area).setClip()
        colors[0].setFill()
        area.fill()

        switch controller.visualizationMode {
        case .off:
            NSGraphicsContext.restoreGraphicsState()
            return
        case .oscilloscope:
            drawOscilloscope(controller.waveform, colors: colors, in: area)
            NSGraphicsContext.restoreGraphicsState()
            return
        case .spectrum:
            break
        }

        let levels = controller.spectrum
        let peaks = controller.spectrumPeaks
        guard !levels.isEmpty, controller.isPlaying || levels.contains(where: { $0 > 0.001 }) else {
            NSGraphicsContext.restoreGraphicsState()
            return
        }

        let pitch: CGFloat = 4          // 3px bar + 1px gap
        let barWidth: CGFloat = 3
        let rows = Int(area.height)     // 16
        let barCount = min(levels.count, Int(area.width / pitch))

        for i in 0..<barCount {
            let level = CGFloat(max(0, min(1, levels[i])))
            let filled = Int((level * CGFloat(rows)).rounded())
            let x = area.minX + CGFloat(i) * pitch
            for row in 0..<filled {
                // Row 0 = bottom. Winamp viscolor.txt: index 2 = top of the
                // bar, index 17 = bottom, so the bottom row maps to 17.
                let colorIndex = AnalyzerColors.index(forRow: row, rowCount: rows)
                colors[colorIndex].setFill()
                let y = area.maxY - CGFloat(row + 1)
                NSRect(x: x, y: y, width: barWidth, height: 1).fill()
            }
            // Falling peak cap (palette index 23), floating above the bar.
            let peak = CGFloat(max(0, min(1, i < peaks.count ? peaks[i] : 0)))
            let peakRow = Int((peak * CGFloat(rows)).rounded())
            if peakRow > 0 {
                colors[23].setFill()
                let y = area.maxY - CGFloat(peakRow)
                NSRect(x: x, y: y, width: barWidth, height: 1).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawOscilloscope(_ samples: [Float], colors: [NSColor], in area: CGRect) {
        guard samples.count > 1 else { return }
        NSGraphicsContext.current?.shouldAntialias = false
        let path = NSBezierPath()
        path.lineWidth = 1
        for (index, value) in samples.enumerated() {
            let point = CGPoint(x: area.minX + CGFloat(index) + 0.5,
                                y: max(area.minY + 0.5,
                                       min(area.maxY - 0.5, area.midY - CGFloat(value) * 7)))
            if index == 0 { path.move(to: point) } else { path.line(to: point) }
        }
        colors[18].setStroke()
        path.stroke()
    }

    private func drawTitle(_ skin: Skin, _ controller: PlayerController) {
        let image = skin.renderLCDText(sliderMessage ?? controller.displayTitle)
        let w = image.size.width
        let h = image.size.height
        let y = titleRegion.minY + (titleRegion.height - h) / 2
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .none
        NSBezierPath(rect: titleRegion).setClip()
        if w <= titleRegion.width {
            image.draw(in: CGRect(x: titleRegion.minX, y: y, width: w, height: h))
        } else {
            let gap: CGFloat = 24
            let span = w + gap
            var x = titleRegion.minX - marqueeOffset.truncatingRemainder(dividingBy: span)
            while x < titleRegion.maxX {
                image.draw(in: CGRect(x: x, y: y, width: w, height: h))
                x += span
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: Slider geometry

    private func volumeThumbRect() -> CGRect {
        let bar = Layout.volumeBar
        let f = CGFloat(controller?.volume ?? 0)
        let x = bar.minX + f * (bar.width - Layout.volumeThumb.width)
        return CGRect(x: x, y: bar.midY - Layout.volumeThumb.height / 2,
                      width: Layout.volumeThumb.width, height: Layout.volumeThumb.height)
    }

    private func balanceThumbRect() -> CGRect {
        let bar = Layout.balanceBar
        // balance -1...+1 maps across the track.
        let f = CGFloat((controller?.balance ?? 0) + 1) / 2
        let x = bar.minX + f * (bar.width - Layout.volumeThumb.width)
        return CGRect(x: x, y: bar.midY - Layout.volumeThumb.height / 2,
                      width: Layout.volumeThumb.width, height: Layout.volumeThumb.height)
    }

    private func posThumbRect() -> CGRect {
        let bar = Layout.posBar
        let f = CGFloat(controller?.seekFraction ?? 0)
        let x = bar.minX + f * (bar.width - Layout.posThumb.width)
        return CGRect(x: x, y: bar.midY - Layout.posThumb.height / 2,
                      width: Layout.posThumb.width, height: Layout.posThumb.height)
    }

    // MARK: Hit testing

    private func control(at p: CGPoint) -> Hit? {
        if shaded {
            if Layout.shadeCloseButton.contains(p) { return .shadeClose }
            if Layout.shadeRestoreButton.contains(p) { return .shadeRestore }
            if Layout.shadeMinimizeButton.contains(p) { return .shadeMinimize }
            if Layout.mainShadePosBar.contains(p) { return .shadePos }
            return nil
        }
        if Layout.closeButton.contains(p) { return .close }
        if Layout.shadeButton.contains(p) { return .shade }
        if Layout.minimizeButton.contains(p) { return .minimize }
        if let button = Layout.clutterButton(at: p) {
            switch button {
            case .options: return .clutterOptions
            case .alwaysOnTop: return .clutterAlwaysOnTop
            case .fileInfo: return .clutterFileInfo
            case .doubleSize: return .clutterDoubleSize
            case .visualization: return .clutterVisualization
            }
        }
        if Layout.prevButton.contains(p) { return .prev }
        if Layout.playButton.contains(p) { return .play }
        if Layout.pauseButton.contains(p) { return .pause }
        if Layout.stopButton.contains(p) { return .stop }
        if Layout.nextButton.contains(p) { return .next }
        if Layout.ejectButton.contains(p) { return .eject }
        if Layout.shuffleButton.contains(p) { return .shuffle }
        if Layout.repeatButton.contains(p) { return .repeatButton }
        if Layout.eqToggleButton.contains(p) { return .eqToggle }
        if Layout.playlistToggleButton.contains(p) { return .plToggle }
        if Layout.posBar.contains(p) { return .posbar }
        if Layout.volumeBar.contains(p) { return .volume }
        if Layout.balanceBar.contains(p) { return .balance }
        if Layout.timeArea.contains(p) { return .timeDisplay }
        if Layout.visArea.contains(p) { return .visualizer }
        return nil
    }

    override func shadeToggleRegion() -> CGRect {
        shaded ? CGRect(x: 0, y: 0, width: 188, height: Layout.shadeHeight)
               : CGRect(x: 0, y: 0, width: 244, height: Layout.titlebar.height)
    }

    override func isDraggable(at point: CGPoint) -> Bool {
        control(at: point) == nil
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        if handleShadeDoubleClick(event) { return }
        let p = convert(event.locationInWindow, from: nil)
        guard let hit = control(at: p) else {
            super.mouseDown(with: event)   // window drag
            return
        }
        switch hit {
        case .posbar, .volume, .balance, .shadePos:
            activeSlider = hit
            updateSlider(hit, at: p)
        default:
            pressedButton = hit
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let slider = activeSlider {
            updateSlider(slider, at: p)
            return
        }
        if let button = pressedButton {
            let stillInside = control(at: p) == button
            if (stillInside && pressedButton == nil) || (!stillInside && pressedButton != nil) {
                needsDisplay = true
            }
            pressedButton = stillInside ? button : nil
            needsDisplay = true
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if activeSlider != nil {
            activeSlider = nil
            sliderMessage = nil
            needsDisplay = true
            return
        }
        if let button = pressedButton {
            pressedButton = nil
            needsDisplay = true
            if control(at: p) == button {
                fire(button)
            }
            return
        }
        super.mouseUp(with: event)
    }

    private func updateSlider(_ slider: Hit, at p: CGPoint) {
        switch slider {
        case .volume:
            let bar = Layout.volumeBar
            let f = max(0, min(1, (p.x - bar.minX) / bar.width))
            controller?.setVolume(Float(f))
            sliderMessage = "Volume: \(Int((f * 100).rounded()))%"
        case .posbar:
            let bar = Layout.posBar
            let f = max(0, min(1, (p.x - bar.minX) / bar.width))
            let duration = controller?.duration ?? 0
            sliderMessage = "Seek to: \(TimeDisplayMode.elapsed.text(elapsed: duration * f, duration: duration))/\(TimeDisplayMode.elapsed.text(elapsed: duration, duration: duration))"
            controller?.seek(toFraction: Double(f))
        case .balance:
            let bar = Layout.balanceBar
            let f = max(0, min(1, (p.x - bar.minX) / bar.width))
            let balance = Double(f) * 2 - 1
            controller?.setBalance(balance)
            let percent = Int((abs(balance) * 100).rounded())
            sliderMessage = percent == 0 ? "Balance: Center" : "Balance: \(percent)% \(balance < 0 ? "Left" : "Right")"
        case .shadePos:
            let bar = Layout.mainShadePosBar
            let f = (p.x - bar.minX) / bar.width
            controller?.seek(toFraction: Double(max(0, min(1, f))))
        default:
            break
        }
        needsDisplay = true
    }

    func debugPreviewSlider(_ name: String) {
        switch name {
        case "volume": updateSlider(.volume, at: CGPoint(x: Layout.volumeBar.minX + Layout.volumeBar.width * 0.78,
                                                       y: Layout.volumeBar.midY))
        case "balance": updateSlider(.balance, at: CGPoint(x: Layout.balanceBar.minX + Layout.balanceBar.width * 0.35,
                                                         y: Layout.balanceBar.midY))
        case "seek": updateSlider(.posbar, at: CGPoint(x: Layout.posBar.minX + Layout.posBar.width * 0.42,
                                                    y: Layout.posBar.midY))
        default: break
        }
    }

    private func fire(_ hit: Hit) {
        guard let controller else { return }
        switch hit {
        case .close: NSApp.terminate(nil)
        case .minimize: onMinimize?()
        case .prev: controller.previous()
        case .play: controller.play()
        case .pause: controller.togglePlayPause()
        case .stop: controller.stop()
        case .next: controller.next()
        case .eject: onEject?()
        case .shuffle: controller.toggleShuffle()
        case .repeatButton: controller.toggleRepeat()
        case .eqToggle: onToggleEqualizer?()
        case .plToggle: onTogglePlaylist?()
        case .shade: onToggleShade?()
        case .shadeRestore: onToggleShade?()
        case .shadeClose: NSApp.terminate(nil)
        case .shadeMinimize: onMinimize?()
        case .timeDisplay:
            timeDisplayMode = timeDisplayMode == .elapsed ? .remaining : .elapsed
            TimeDisplayStore.save(timeDisplayMode)
        case .visualizer: onCycleVisualization?()
        case .clutterOptions:
            makeContextMenu?().popUp(positioning: nil,
                at: NSPoint(x: Layout.clutterBar.maxX, y: Layout.clutterButton(.options).minY), in: self)
        case .clutterAlwaysOnTop: onToggleAlwaysOnTop?()
        case .clutterFileInfo: onShowTrackInfo?()
        case .clutterVisualization:
            makeVisualizationMenu?().popUp(positioning: nil,
                at: NSPoint(x: Layout.clutterBar.maxX, y: Layout.clutterButton(.visualization).minY), in: self)
        case .clutterDoubleSize: onToggleDoubleSize?()
        default: break
        }
        needsDisplay = true
    }

    func debugPreviewClutter(_ button: String) {
        switch button.lowercased() {
        case "o": pressedButton = .clutterOptions
        case "a": pressedButton = .clutterAlwaysOnTop
        case "i": pressedButton = .clutterFileInfo
        case "d": pressedButton = .clutterDoubleSize
        case "v": pressedButton = .clutterVisualization
        default: return
        }
        needsDisplay = true
    }

    // MARK: Marquee

    private func startMarquee() {
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.marqueeOffset += 2
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        marqueeTimer = timer
    }

    // MARK: Visualizer refresh

    private func startVisualizer() {
        let timer = Timer(timeInterval: 1.0 / 40.0, repeats: true) { [weak self] _ in
            guard let self, self.controller?.isPlaying == true else { return }
            self.controller?.tickVisualizer()
            self.setNeedsDisplay(Layout.visArea)
        }
        RunLoop.main.add(timer, forMode: .common)
        visTimer = timer
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = makeContextMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}
