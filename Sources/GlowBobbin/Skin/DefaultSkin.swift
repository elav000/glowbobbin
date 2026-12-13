import AppKit

/// A code-drawn, original skin that evokes the classic Winamp "base" look
/// without shipping any copyrighted Nullsoft bitmaps. Sprites are generated on
/// demand and cached.
final class DefaultSkin: Skin {
    let name = "GlowBobbin Default"
    let playlistColors = PlaylistColors.classic
    lazy var visualizerColors: [NSColor] = DefaultSkin.defaultVisualizerColors()
    lazy var eqLineColors: [NSColor] = DefaultSkin.defaultEQLineColors()
    let eqPreampLineColor: NSColor = DefaultSkin.defaultEQPreampLineColor()

    private var cache: [SpriteID: NSImage] = [:]

    // Palette
    private let panelTop = NSColor(srgbRed: 0.36, green: 0.37, blue: 0.40, alpha: 1)
    private let panelBottom = NSColor(srgbRed: 0.22, green: 0.23, blue: 0.26, alpha: 1)
    private let bevelLight = NSColor(srgbRed: 0.55, green: 0.56, blue: 0.60, alpha: 1)
    private let bevelDark = NSColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)
    private let lcdBlack = NSColor(srgbRed: 0.0, green: 0.02, blue: 0.0, alpha: 1)
    private let lcdGreen = NSColor(srgbRed: 0.0, green: 0.93, blue: 0.30, alpha: 1)
    private let lcdDim = NSColor(srgbRed: 0.0, green: 0.30, blue: 0.12, alpha: 1)

    func image(_ id: SpriteID) -> NSImage? {
        if let cached = cache[id] { return cached }
        let image = generate(id)
        if let image { cache[id] = image }
        return image
    }

    // MARK: LCD text

    func renderLCDText(_ string: String) -> NSImage {
        let font = NSFont(name: "Monaco", size: 9) ?? .monospacedSystemFont(ofSize: 9, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: lcdGreen]
        let text = string.uppercased() as NSString
        let size = text.size(withAttributes: attrs)
        let imageSize = NSSize(width: max(1, ceil(size.width) + 2), height: 9)
        return NSImage(size: imageSize, flipped: true) { _ in
            text.draw(at: NSPoint(x: 1, y: -1), withAttributes: attrs)
            return true
        }
    }

    func regionPolygons(_ section: RegionSection) -> [[CGPoint]]? { nil }

    func cursor(_ name: CursorName) -> AnimatedCursor? { nil }

    // MARK: Generation

    private func generate(_ id: SpriteID) -> NSImage? {
        switch id {
        case .main: return makeMain()
        case .titlebar(let active): return makeTitlebar(active: active)
        case .buttonClose(let p): return makeTitleButton(glyph: "×", pressed: p)
        case .buttonMinimize(let p): return makeTitleButton(glyph: "–", pressed: p)
        case .buttonShade(let p): return makeTitleButton(glyph: "▾", pressed: p)
        case .clutterBackground: return makeClutterBackground()
        case .clutterSelected(let button): return makeClutterSelected(button)

        case .mainShadeBackground(let active): return makeShadeStrip(active: active, width: 275)
        case .shadeRestore(let p): return makeTitleButton(glyph: "▴", pressed: p)
        case .shadePositionBackground: return nil
        case .shadePositionThumb: return nil
        case .playlistShadeBackground: return makeShadeStrip(active: false, width: 25)

        case .prev(let p): return makeTransport(.prev, pressed: p)
        case .play(let p): return makeTransport(.play, pressed: p)
        case .pause(let p): return makeTransport(.pause, pressed: p)
        case .stop(let p): return makeTransport(.stop, pressed: p)
        case .next(let p): return makeTransport(.next, pressed: p)
        case .eject(let p): return makeTransport(.eject, pressed: p)

        case .posbarBackground: return nil // already painted into the main background
        case .posbarThumb(let p): return makeSliderThumb(size: Layout.posThumb, pressed: p)
        case .volumeThumb(let p): return makeSliderThumb(size: Layout.volumeThumb, pressed: p)
        case .balanceThumb(let p): return makeSliderThumb(size: Layout.volumeThumb, pressed: p)

        case .shuffle(let on, let p): return makeToggle(label: "SHUFFLE", size: Layout.shuffleButton.size, on: on, pressed: p)
        case .repeatButton(let on, let p): return makeToggle(label: "REP", size: Layout.repeatButton.size, on: on, pressed: p)
        case .eqToggle(let on, let p): return makeToggle(label: "EQ", size: Layout.eqToggleButton.size, on: on, pressed: p)
        case .playlistToggle(let on, let p): return makeToggle(label: "PL", size: Layout.playlistToggleButton.size, on: on, pressed: p)

        case .statusPlay: return makeStatus(.play)
        case .statusPause: return makeStatus(.pause)
        case .statusStop: return makeStatus(.stop)
        case .mono(let a): return makeInfoLabel("mono", active: a)
        case .stereo(let a): return makeInfoLabel("stereo", active: a)

        case .digit(let n): return makeDigit(String(n))
        case .digitMinus: return flippedImage(CGSize(width: 5, height: 1)) { _ in self.lcdGreen.setFill(); NSRect(x: 0, y: 0, width: 5, height: 1).fill() }
        case .digitBlank: return makeDigit(" ")

        case .eqMain: return makeEQMain()
        case .eqTitlebar(let active): return makeEQTitlebar(active: active)
        case .eqThumb(let p): return makeSliderThumb(size: Layout.eqThumbSize, pressed: p)

        case .playlistTitleActive: return makePlaylistCenterTitle(active: true)
        case .playlistTitleInactive: return makePlaylistCenterTitle(active: false)
        case .playlistTopTile(let a): return makePlaylistTitleTile(active: a)
        case .playlistTopLeft(let a): return makePlaylistTitleTile(active: a)
        case .playlistTopRight(let a): return makePlaylistTitleTile(active: a)
        case .playlistBottomTile: return makePlaylistBottomTile()
        case .playlistLeftTile, .playlistRightTile: return makePlaylistSideTile()
        case .playlistCloseButton(let p): return makeTitleButton(glyph: "×", pressed: p)
        default: return nil
        }
    }

    // MARK: Drawing helpers

    private func flippedImage(_ size: CGSize, _ draw: @escaping (CGContext) -> Void) -> NSImage {
        NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(ctx)
            return true
        }
    }

    private func bevel(_ ctx: CGContext, _ rect: CGRect, raised: Bool) {
        let light = (raised ? bevelLight : bevelDark).cgColor
        let dark = (raised ? bevelDark : bevelLight).cgColor
        ctx.setLineWidth(1)
        // top + left
        ctx.setStrokeColor(light)
        ctx.stroke(CGRect(x: rect.minX + 0.5, y: rect.minY + 0.5, width: rect.width - 1, height: rect.height - 1))
        ctx.beginPath()
        ctx.setStrokeColor(dark)
        ctx.move(to: CGPoint(x: rect.maxX - 0.5, y: rect.minY + 1))
        ctx.addLine(to: CGPoint(x: rect.maxX - 0.5, y: rect.maxY - 0.5))
        ctx.addLine(to: CGPoint(x: rect.minX + 1, y: rect.maxY - 0.5))
        ctx.strokePath()
    }

    private func verticalGradient(_ ctx: CGContext, _ rect: CGRect, top: NSColor, bottom: NSColor) {
        let colors = [top.cgColor, bottom.cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else {
            ctx.setFillColor(top.cgColor); ctx.fill(rect); return
        }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: rect.minY),
                               end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
        ctx.restoreGState()
    }

    private func recess(_ ctx: CGContext, _ rect: CGRect, fill: NSColor) {
        ctx.setFillColor(fill.cgColor)
        ctx.fill(rect)
        bevel(ctx, rect, raised: false)
    }

    // MARK: Main window

    private func makeMain() -> NSImage {
        flippedImage(Layout.mainSize) { ctx in
            let full = CGRect(origin: .zero, size: Layout.mainSize)
            self.verticalGradient(ctx, full, top: self.panelTop, bottom: self.panelBottom)
            self.bevel(ctx, full, raised: true)

            // LCD display recess (time + title + info)
            let lcd = CGRect(x: 20, y: 22, width: 244, height: 30)
            self.recess(ctx, lcd, fill: self.lcdBlack)

            // colon between minutes/seconds
            ctx.setFillColor(self.lcdGreen.cgColor)
            ctx.fill(CGRect(x: 71, y: 30, width: 2, height: 2))
            ctx.fill(CGRect(x: 71, y: 35, width: 2, height: 2))

            // kbps / kHz labels (values are drawn by the view)
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7, weight: .semibold),
                .foregroundColor: self.lcdGreen
            ]
            ("kbps" as NSString).draw(at: NSPoint(x: 128, y: 42), withAttributes: labelAttrs)
            ("kHz" as NSString).draw(at: NSPoint(x: 168, y: 42), withAttributes: labelAttrs)

            // slider troughs
            self.recess(ctx, Layout.posBar, fill: self.panelBottom)
            self.recess(ctx, Layout.volumeBar, fill: self.panelBottom)
            self.recess(ctx, Layout.balanceBar, fill: self.panelBottom)
        }
    }

    private func makeTitlebar(active: Bool) -> NSImage {
        makeTitlebar(active: active, title: "G L O W B O B B I N")
    }

    private func makeTitlebar(active: Bool, title: String) -> NSImage {
        flippedImage(Layout.titlebar.size) { ctx in
            let rect = CGRect(origin: .zero, size: Layout.titlebar.size)
            let top = active ? NSColor(srgbRed: 0.30, green: 0.42, blue: 0.62, alpha: 1)
                             : NSColor(srgbRed: 0.30, green: 0.31, blue: 0.34, alpha: 1)
            let bottom = active ? NSColor(srgbRed: 0.16, green: 0.24, blue: 0.40, alpha: 1)
                                : NSColor(srgbRed: 0.20, green: 0.21, blue: 0.24, alpha: 1)
            self.verticalGradient(ctx, rect, top: top, bottom: bottom)
            self.bevel(ctx, rect, raised: true)

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold),
                .foregroundColor: active ? NSColor.white : NSColor(white: 0.7, alpha: 1)
            ]
            let titleString = title as NSString
            let size = titleString.size(withAttributes: attrs)
            titleString.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: 2), withAttributes: attrs)
        }
    }

    private func makeShadeStrip(active: Bool, width: CGFloat) -> NSImage {
        flippedImage(CGSize(width: width, height: Layout.shadeHeight)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: width, height: Layout.shadeHeight)
            let top = active ? NSColor(srgbRed: 0.30, green: 0.42, blue: 0.62, alpha: 1)
                             : NSColor(srgbRed: 0.30, green: 0.31, blue: 0.34, alpha: 1)
            let bottom = active ? NSColor(srgbRed: 0.16, green: 0.24, blue: 0.40, alpha: 1)
                                : NSColor(srgbRed: 0.20, green: 0.21, blue: 0.24, alpha: 1)
            self.verticalGradient(ctx, rect, top: top, bottom: bottom)
            self.bevel(ctx, rect, raised: true)
        }
    }

    private func makeTitleButton(glyph: String, pressed: Bool) -> NSImage {
        flippedImage(CGSize(width: 9, height: 9)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: 9, height: 9)
            ctx.setFillColor((pressed ? self.panelBottom : self.panelTop).cgColor)
            ctx.fill(rect)
            self.bevel(ctx, rect, raised: !pressed)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold),
                .foregroundColor: NSColor(white: 0.85, alpha: 1)
            ]
            let g = glyph as NSString
            let s = g.size(withAttributes: attrs)
            g.draw(at: NSPoint(x: (9 - s.width) / 2, y: (9 - s.height) / 2), withAttributes: attrs)
        }
    }

    private func makeClutterBackground() -> NSImage {
        flippedImage(Layout.clutterBar.size) { ctx in
            ctx.setFillColor(self.panelBottom.cgColor)
            ctx.fill(CGRect(origin: .zero, size: Layout.clutterBar.size))
            for button in ClutterButton.allCases {
                let area = Layout.clutterButton(button).offsetBy(dx: -Layout.clutterBar.minX,
                                                                 dy: -Layout.clutterBar.minY)
                self.drawClutterLetter(button, in: area,
                    color: button == .doubleSize ? self.bevelDark : self.bevelLight)
            }
        }
    }

    private func makeClutterSelected(_ button: ClutterButton) -> NSImage {
        let size = Layout.clutterButton(button).size
        return flippedImage(size) { ctx in
            ctx.setFillColor(self.bevelDark.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            self.drawClutterLetter(button, in: CGRect(origin: .zero, size: size),
                                   color: self.lcdGreen)
        }
    }

    private func drawClutterLetter(_ button: ClutterButton, in rect: CGRect, color: NSColor) {
        let letter: String
        switch button {
        case .options: letter = "O"
        case .alwaysOnTop: letter = "A"
        case .fileInfo: letter = "I"
        case .doubleSize: letter = "D"
        case .visualization: letter = "V"
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 7, weight: .bold),
            .foregroundColor: color
        ]
        let string = letter as NSString
        let size = string.size(withAttributes: attrs)
        string.draw(at: NSPoint(x: rect.minX + (rect.width - size.width) / 2,
                                y: rect.minY + (rect.height - size.height) / 2),
                    withAttributes: attrs)
    }

    // MARK: Transport buttons

    private enum Transport { case prev, play, pause, stop, next, eject }

    private func makeTransport(_ kind: Transport, pressed: Bool) -> NSImage {
        let size: CGSize
        switch kind {
        case .prev: size = Layout.prevButton.size
        case .play: size = Layout.playButton.size
        case .pause: size = Layout.pauseButton.size
        case .stop: size = Layout.stopButton.size
        case .next: size = Layout.nextButton.size
        case .eject: size = Layout.ejectButton.size
        }
        return flippedImage(size) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            self.verticalGradient(ctx, rect, top: pressed ? self.panelBottom : self.panelTop,
                                  bottom: pressed ? self.panelBottom : self.panelBottom)
            self.bevel(ctx, rect, raised: !pressed)
            ctx.setFillColor(NSColor(white: 0.88, alpha: 1).cgColor)
            let off = pressed ? CGPoint(x: 1, y: 1) : .zero
            ctx.saveGState()
            ctx.translateBy(x: off.x, y: off.y)
            self.drawGlyph(ctx, kind: kind, in: rect)
            ctx.restoreGState()
        }
    }

    private func drawGlyph(_ ctx: CGContext, kind: Transport, in rect: CGRect) {
        let cx = rect.midX, cy = rect.midY
        func triangle(_ x: CGFloat, _ dir: CGFloat, _ w: CGFloat = 5, _ h: CGFloat = 8) {
            ctx.beginPath()
            ctx.move(to: CGPoint(x: x, y: cy - h/2))
            ctx.addLine(to: CGPoint(x: x, y: cy + h/2))
            ctx.addLine(to: CGPoint(x: x + dir * w, y: cy))
            ctx.closePath(); ctx.fillPath()
        }
        switch kind {
        case .play: triangle(cx - 2, 1)
        case .prev:
            triangle(cx + 1, -1, 4, 8)
            triangle(cx - 3, -1, 4, 8)
            ctx.fill(CGRect(x: cx - 6, y: cy - 4, width: 2, height: 8))
        case .next:
            triangle(cx - 1, 1, 4, 8)
            triangle(cx + 3, 1, 4, 8)
            ctx.fill(CGRect(x: cx + 4, y: cy - 4, width: 2, height: 8))
        case .pause:
            ctx.fill(CGRect(x: cx - 4, y: cy - 4, width: 2, height: 8))
            ctx.fill(CGRect(x: cx + 1, y: cy - 4, width: 2, height: 8))
        case .stop:
            ctx.fill(CGRect(x: cx - 4, y: cy - 4, width: 8, height: 8))
        case .eject:
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx - 5, y: cy + 1))
            ctx.addLine(to: CGPoint(x: cx + 5, y: cy + 1))
            ctx.addLine(to: CGPoint(x: cx, y: cy - 4))
            ctx.closePath(); ctx.fillPath()
            ctx.fill(CGRect(x: cx - 5, y: cy + 3, width: 10, height: 2))
        }
    }

    // MARK: Sliders

    private func makeSliderThumb(size: CGSize, pressed: Bool) -> NSImage {
        flippedImage(size) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            self.verticalGradient(ctx, rect, top: pressed ? self.bevelLight : self.panelTop,
                                  bottom: self.panelBottom)
            self.bevel(ctx, rect, raised: true)
            ctx.setStrokeColor(self.bevelDark.cgColor)
            ctx.setLineWidth(1)
            let gx = rect.midX
            ctx.strokeLineSegments(between: [
                CGPoint(x: gx - 0.5, y: rect.minY + 2), CGPoint(x: gx - 0.5, y: rect.maxY - 2)
            ])
        }
    }

    // MARK: Toggles

    private func makeToggle(label: String, size: CGSize, on: Bool, pressed: Bool) -> NSImage {
        flippedImage(size) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            self.verticalGradient(ctx, rect, top: self.panelTop, bottom: self.panelBottom)
            self.bevel(ctx, rect, raised: !pressed)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7, weight: .bold),
                .foregroundColor: on ? self.lcdGreen : self.lcdDim
            ]
            let s = label as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: (rect.width - sz.width) / 2, y: (rect.height - sz.height) / 2 + 1),
                   withAttributes: attrs)
        }
    }

    // MARK: Status + info

    private func makeStatus(_ kind: Transport) -> NSImage {
        flippedImage(CGSize(width: 9, height: 9)) { ctx in
            ctx.setFillColor(self.lcdGreen.cgColor)
            let rect = CGRect(x: 0, y: 0, width: 9, height: 9)
            switch kind {
            case .pause:
                ctx.fill(CGRect(x: 1, y: 1, width: 2, height: 7))
                ctx.fill(CGRect(x: 5, y: 1, width: 2, height: 7))
            case .stop:
                ctx.fill(CGRect(x: 1, y: 1, width: 7, height: 7))
            default:
                ctx.beginPath()
                ctx.move(to: CGPoint(x: 1, y: 1))
                ctx.addLine(to: CGPoint(x: 1, y: 8))
                ctx.addLine(to: CGPoint(x: 8, y: rect.midY))
                ctx.closePath(); ctx.fillPath()
            }
        }
    }

    private func makeInfoLabel(_ text: String, active: Bool) -> NSImage {
        flippedImage(CGSize(width: 29, height: 12)) { _ in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold),
                .foregroundColor: active ? self.lcdGreen : self.lcdDim
            ]
            (text as NSString).draw(at: NSPoint(x: 0, y: 1), withAttributes: attrs)
        }
    }

    private func makeDigit(_ digit: String) -> NSImage {
        flippedImage(Layout.digitSize) { _ in
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont(name: "Monaco", size: 13) ?? .monospacedDigitSystemFont(ofSize: 13, weight: .bold),
                .foregroundColor: self.lcdGreen
            ]
            let s = digit as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: (Layout.digitSize.width - sz.width) / 2, y: -1), withAttributes: attrs)
        }
    }

    // MARK: Equalizer window

    private func makeEQMain() -> NSImage {
        flippedImage(Layout.eqSize) { ctx in
            let full = CGRect(origin: .zero, size: Layout.eqSize)
            self.verticalGradient(ctx, full, top: self.panelTop, bottom: self.panelBottom)
            self.bevel(ctx, full, raised: true)

            // ON / AUTO / PRESETS labels (static, aesthetic only)
            self.drawEQButton(ctx, "ON", CGRect(x: 14, y: 18, width: 26, height: 12), lit: false)
            self.drawEQButton(ctx, "AUTO", CGRect(x: 40, y: 18, width: 33, height: 12), lit: false)
            self.drawEQButton(ctx, "PRESETS", CGRect(x: 217, y: 18, width: 44, height: 12), lit: false)

            // Curve graph recess with a flat green line
            let graph = CGRect(x: 86, y: 17, width: 113, height: 19)
            self.recess(ctx, graph, fill: self.lcdBlack)
            ctx.setStrokeColor(self.lcdGreen.cgColor)
            ctx.setLineWidth(1)
            ctx.strokeLineSegments(between: [
                CGPoint(x: graph.minX + 3, y: graph.midY),
                CGPoint(x: graph.maxX - 3, y: graph.midY)
            ])

            // Slider troughs (preamp + 10 bands)
            let top = Layout.eqBandTop
            let height = Layout.eqBandBackgroundSize.height
            func trough(_ x: CGFloat) {
                let r = CGRect(x: x, y: top, width: Layout.eqBandBackgroundSize.width, height: height)
                self.recess(ctx, r, fill: self.panelBottom)
                ctx.setStrokeColor(self.bevelDark.cgColor)
                ctx.strokeLineSegments(between: [
                    CGPoint(x: r.midX - 0.5, y: r.minY + 2), CGPoint(x: r.midX - 0.5, y: r.maxY - 2)
                ])
            }
            trough(Layout.eqPreampX)
            for x in Layout.eqBandX { trough(x) }
        }
    }

    private func drawEQButton(_ ctx: CGContext, _ label: String, _ rect: CGRect, lit: Bool) {
        self.verticalGradient(ctx, rect, top: panelTop, bottom: panelBottom)
        bevel(ctx, rect, raised: true)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 7, weight: .bold),
            .foregroundColor: lit ? lcdGreen : NSColor(white: 0.75, alpha: 1)
        ]
        let s = label as NSString
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: rect.midX - sz.width / 2, y: rect.midY - sz.height / 2 + 1), withAttributes: attrs)
    }

    private func makeEQTitlebar(active: Bool) -> NSImage {
        makeTitlebar(active: active, title: "E Q U A L I Z E R")
    }

    // MARK: Playlist tiles

    private func makePlaylistTitleTile(active: Bool) -> NSImage {
        flippedImage(CGSize(width: 25, height: Layout.playlistTitleHeight)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: 25, height: Layout.playlistTitleHeight)
            let top = active ? NSColor(srgbRed: 0.30, green: 0.42, blue: 0.62, alpha: 1)
                             : NSColor(srgbRed: 0.28, green: 0.29, blue: 0.32, alpha: 1)
            self.verticalGradient(ctx, rect, top: top, bottom: self.panelBottom)
            ctx.setStrokeColor(self.bevelDark.cgColor)
            ctx.stroke(CGRect(x: 0, y: rect.maxY - 0.5, width: 25, height: 0.5))
        }
    }

    private func makePlaylistCenterTitle(active: Bool) -> NSImage {
        let size = CGSize(width: 100, height: Layout.playlistTitleHeight)
        return flippedImage(size) { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let top = active ? NSColor(srgbRed: 0.30, green: 0.42, blue: 0.62, alpha: 1)
                             : NSColor(srgbRed: 0.28, green: 0.29, blue: 0.32, alpha: 1)
            self.verticalGradient(ctx, rect, top: top, bottom: self.panelBottom)
            ctx.setStrokeColor(self.bevelDark.cgColor)
            ctx.stroke(CGRect(x: 0, y: rect.maxY - 0.5, width: size.width, height: 0.5))

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 8, weight: .bold),
                .foregroundColor: active ? NSColor.white : NSColor(white: 0.7, alpha: 1)
            ]
            let title = "GLOWBOBBIN" as NSString
            let textSize = title.size(withAttributes: attrs)
            title.draw(at: NSPoint(x: (size.width - textSize.width) / 2,
                                   y: (size.height - textSize.height) / 2),
                       withAttributes: attrs)
        }
    }

    private func makePlaylistBottomTile() -> NSImage {
        flippedImage(CGSize(width: 25, height: Layout.playlistBottomHeight)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: 25, height: Layout.playlistBottomHeight)
            self.verticalGradient(ctx, rect, top: self.panelTop, bottom: self.panelBottom)
        }
    }

    private func makePlaylistSideTile() -> NSImage {
        flippedImage(CGSize(width: Layout.playlistBorder, height: 29)) { ctx in
            let rect = CGRect(x: 0, y: 0, width: Layout.playlistBorder, height: 29)
            self.verticalGradient(ctx, rect, top: self.panelTop, bottom: self.panelBottom)
        }
    }

    // MARK: Shared palettes

    /// Fallback classic-green analyzer palette (24 entries).
    static func defaultVisualizerColors() -> [NSColor] {
        func c(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
        }
        var colors = [c(0, 0, 0), c(24, 33, 41)]                       // 0 bg, 1 dots
        // 2...17: index 2 = TOP of the bar (hot), index 17 = BOTTOM (green),
        // matching Winamp's viscolor.txt orientation. Authored bottom→top green
        // → orange, then reversed so index 2 holds the hot end.
        let gradient = [
            (0, 200, 0), (24, 209, 0), (48, 218, 0), (72, 226, 0),
            (96, 234, 0), (120, 241, 0), (144, 247, 0), (168, 252, 0),
            (192, 255, 0), (216, 240, 0), (240, 220, 0), (255, 196, 0),
            (255, 168, 0), (255, 136, 0), (255, 104, 0), (255, 72, 0)
        ]
        for (r, g, b) in gradient.reversed() { colors.append(c(r, g, b)) }
        colors.append(contentsOf: [c(255, 255, 255), c(214, 214, 222),  // 18,19 osc
                                   c(181, 181, 195), c(148, 148, 170),   // 20,21 osc
                                   c(115, 115, 145)])                    // 22 osc
        colors.append(c(255, 255, 255))                                  // 23 peak
        return colors
    }

    /// A synthetic 19-stop EQ line gradient, cold (bottom) → hot (top):
    /// green → yellow → red. Also the shared fallback when a `.wsz` skin's
    /// eqmain line row can't be read.
    static func defaultEQLineColors() -> [NSColor] {
        let stops: [(CGFloat, CGFloat, CGFloat)] = [
            (0.0, 0.85, 0.30),   // green (bottom)
            (0.90, 0.85, 0.20),  // yellow (mid)
            (0.90, 0.20, 0.20)   // red (top)
        ]
        return (0..<19).map { i in
            let t = CGFloat(i) / 18.0
            let seg = t * 2
            let (a, b) = seg < 1 ? (stops[0], stops[1]) : (stops[1], stops[2])
            let f = seg < 1 ? seg : seg - 1
            return NSColor(srgbRed: a.0 + (b.0 - a.0) * f,
                           green: a.1 + (b.1 - a.1) * f,
                           blue: a.2 + (b.2 - a.2) * f, alpha: 1)
        }
    }

    /// Light steel-blue preamp reference line, matching classic skins; also the
    /// fallback when a `.wsz` skin's `EQ_PREAMP_LINE` pixel can't be read.
    static func defaultEQPreampLineColor() -> NSColor {
        NSColor(srgbRed: 185 / 255, green: 202 / 255, blue: 221 / 255, alpha: 1)
    }
}
