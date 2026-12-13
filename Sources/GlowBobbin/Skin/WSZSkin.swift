import AppKit

/// A `Skin` backed by a classic Winamp `.wsz` archive. BMP sheets are decoded
/// once and sprites are cropped on demand. Any sprite the archive can't provide
/// (missing bmp, unknown glyph) falls back to the procedural `DefaultSkin`, so
/// partial skins still render completely.
final class WSZSkin: Skin {
    let name: String
    private(set) var playlistColors: PlaylistColors = .classic
    private(set) var visualizerColors: [NSColor] = DefaultSkin.defaultVisualizerColors()
    private(set) var eqLineColors: [NSColor] = DefaultSkin.defaultEQLineColors()
    private(set) var eqPreampLineColor: NSColor = DefaultSkin.defaultEQPreampLineColor()

    private let entries: [String: Data]
    private let fallback = DefaultSkin()

    private var sheetCache: [String: CGImage?] = [:]
    private var spriteCache: [SpriteID: NSImage?] = [:]
    private var cursorCache: [CursorName: AnimatedCursor?] = [:]
    private lazy var regions: [RegionSection: [[CGPoint]]] = {
        guard let data = entries["region.txt"],
              let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else { return [:] }
        return RegionParser.parse(text)
    }()

    /// Build from raw `.wsz` file bytes. Returns nil if the archive can't be
    /// read or contains no usable bitmaps.
    init?(wszData: Data, name: String) {
        guard let entries = ZipArchive.entries(from: wszData) else { return nil }
        // Require at least the main background to consider it a real skin.
        guard entries["main.bmp"] != nil else { return nil }
        self.entries = entries
        self.name = name
        if let text = entries["pledit.txt"], let str = String(data: text, encoding: .utf8)
            ?? String(data: text, encoding: .isoLatin1) {
            parsePlaylistColors(str)
        }
        if let text = entries["viscolor.txt"], let str = String(data: text, encoding: .utf8)
            ?? String(data: text, encoding: .isoLatin1) {
            parseVisualizerColors(str)
        }
        if let colors = readEQLineColors() { eqLineColors = colors }
        if let preamp = readEQPreampLineColor() { eqPreampLineColor = preamp }
    }

    // MARK: Skin

    func image(_ id: SpriteID) -> NSImage? {
        if let cached = spriteCache[id] { return cached ?? fallback.image(id) }
        let produced = produce(id)
        spriteCache[id] = produced
        return produced ?? fallback.image(id)
    }

    func renderLCDText(_ string: String) -> NSImage {
        guard sheet("text.bmp") != nil else { return fallback.renderLCDText(string) }
        let lower = string.lowercased()
        let cw = WinampSprites.charWidth, ch = WinampSprites.charHeight
        let width = max(cw, cw * CGFloat(lower.count))
        let image = NSImage(size: NSSize(width: width, height: ch))
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .none
        var x: CGFloat = 0
        for character in lower {
            if let glyph = crop(WinampSprites.fontCrop(for: character)) {
                glyph.draw(in: CGRect(x: x, y: 0, width: cw, height: ch))
            }
            x += cw
        }
        image.unlockFocus()
        return image
    }

    func regionPolygons(_ section: RegionSection) -> [[CGPoint]]? {
        regions[section]
    }

    func cursor(_ name: CursorName) -> AnimatedCursor? {
        if let cached = cursorCache[name] { return cached }
        let built: AnimatedCursor?
        if let data = entries[name.fileName], let steps = ANIDecoder.decode([UInt8](data)) {
            built = AnimatedCursor(steps: steps)
        } else {
            built = nil
        }
        cursorCache[name] = built
        return built
    }

    // MARK: Sprite production

    private func produce(_ id: SpriteID) -> NSImage? {
        switch id {
        case .main: return crop(WinampSprites.mainBackground)
        case .titlebar(let active): return crop(active ? .init("titlebar.bmp", 27, 0, 275, 14)
                                                       : .init("titlebar.bmp", 27, 15, 275, 14))
        case .buttonClose(let p): return crop(p ? WinampSprites.closeButtonDepressed : WinampSprites.closeButton)
        case .buttonMinimize(let p): return crop(p ? WinampSprites.minimizeButtonDepressed : WinampSprites.minimizeButton)
        case .buttonShade(let p): return crop(p ? WinampSprites.shadeButtonDepressed : WinampSprites.shadeButton)
        case .clutterBackground: return crop(WinampSprites.clutterBackground)
        case .clutterSelected(let button):
            switch button {
            case .options: return crop(WinampSprites.clutterOSelected)
            case .alwaysOnTop: return crop(WinampSprites.clutterASelected)
            case .fileInfo: return crop(WinampSprites.clutterISelected)
            case .doubleSize: return crop(WinampSprites.clutterDSelected)
            case .visualization: return crop(WinampSprites.clutterVSelected)
            }

        case .mainShadeBackground(let active): return crop(active ? WinampSprites.shadeBackgroundSelected : WinampSprites.shadeBackground)
        case .shadeRestore(let p): return crop(p ? WinampSprites.shadeRestoreButtonDepressed : WinampSprites.shadeRestoreButton)
        case .shadePositionBackground: return crop(WinampSprites.shadePositionBackground)
        case .shadePositionThumb: return crop(WinampSprites.shadePositionThumb)
        case .playlistShadeBackground: return crop(WinampSprites.plShadeBackground)

        case .prev(let p): return crop(p ? WinampSprites.prevActive : WinampSprites.prev)
        case .play(let p): return crop(p ? WinampSprites.playActive : WinampSprites.play)
        case .pause(let p): return crop(p ? WinampSprites.pauseActive : WinampSprites.pause)
        case .stop(let p): return crop(p ? WinampSprites.stopActive : WinampSprites.stop)
        case .next(let p): return crop(p ? WinampSprites.nextActive : WinampSprites.next)
        case .eject(let p): return crop(p ? WinampSprites.ejectActive : WinampSprites.eject)

        case .posbarBackground: return crop(WinampSprites.posBackground)
        case .posbarThumb(let p): return crop(p ? WinampSprites.posThumbSelected : WinampSprites.posThumb)
        case .volumeThumb(let p): return crop(p ? WinampSprites.volumeThumbSelected : WinampSprites.volumeThumb)
        case .balanceThumb(let p): return crop(p ? WinampSprites.balanceThumbSelected : WinampSprites.balanceThumb)
        case .volumeBackground(let frame): return crop(WinampSprites.volumeBackground(frame: frame))
        case .balanceBackground(let frame): return crop(WinampSprites.balanceBackground(frame: frame))

        case .shuffle(let on, let p):
            return crop(on ? (p ? WinampSprites.shuffleSelectedDepressed : WinampSprites.shuffleSelected)
                           : (p ? WinampSprites.shuffleDepressed : WinampSprites.shuffle))
        case .repeatButton(let on, let p):
            return crop(on ? (p ? WinampSprites.repeatSelectedDepressed : WinampSprites.repeatSelected)
                           : (p ? WinampSprites.repeatDepressed : WinampSprites.repeatOff))
        case .eqToggle(let on, let p):
            return crop(on ? (p ? WinampSprites.eqButtonDepressedSelected : WinampSprites.eqButtonSelected)
                           : (p ? WinampSprites.eqButtonDepressed : WinampSprites.eqButton))
        case .playlistToggle(let on, let p):
            return crop(on ? (p ? WinampSprites.plButtonDepressedSelected : WinampSprites.plButtonSelected)
                           : (p ? WinampSprites.plButtonDepressed : WinampSprites.plButton))

        case .statusPlay: return crop(WinampSprites.statusPlaying)
        case .statusPause: return crop(WinampSprites.statusPaused)
        case .statusStop: return crop(WinampSprites.statusStopped)
        case .mono(let a): return crop(a ? WinampSprites.monoSelected : WinampSprites.mono)
        case .stereo(let a): return crop(a ? WinampSprites.stereoSelected : WinampSprites.stereo)

        case .digit(let n): return crop(WinampSprites.digit(n)) ?? crop(WinampSprites.digitEx(n))
        case .digitMinus: return crop(WinampSprites.minusSign) ?? crop(WinampSprites.minusSignEx)
        case .digitBlank: return nil

        case .eqMain: return crop(WinampSprites.eqBackground)
        case .eqTitlebar(let active): return crop(active ? WinampSprites.eqTitleBarSelected : WinampSprites.eqTitleBar)
        case .eqThumb(let p): return crop(p ? WinampSprites.eqSliderThumbSelected : WinampSprites.eqSliderThumb)
        case .eqSliderTrack(let frame): return crop(WinampSprites.eqSliderBackground(frame: frame))
        case .eqOnButton(let on): return crop(on ? WinampSprites.eqOnButtonSelected : WinampSprites.eqOnButton)
        case .eqAutoButton(let on): return crop(on ? WinampSprites.eqAutoButtonSelected : WinampSprites.eqAutoButton)
        case .eqPresetsButton: return crop(WinampSprites.eqPresetsButton)
        case .eqGraphBackground: return crop(WinampSprites.eqGraphBackground)

        case .playlistTitleActive: return crop(WinampSprites.plTitleBarSelected)
        case .playlistTitleInactive: return crop(WinampSprites.plTitleBar)
        case .playlistTopTile(let a): return crop(a ? WinampSprites.plTitleTileSelected : WinampSprites.plTitleTile)
        case .playlistTopLeft(let a): return crop(a ? WinampSprites.plTopLeftSelected : WinampSprites.plTopLeft)
        case .playlistTopRight(let a): return crop(a ? WinampSprites.plTopRightSelected : WinampSprites.plTopRight)
        case .playlistBottomLeft: return crop(WinampSprites.plBottomLeft)
        case .playlistBottomRight: return crop(WinampSprites.plBottomRight)
        case .playlistBottomTile: return crop(WinampSprites.plBottomTile)
        case .playlistLeftTile: return crop(WinampSprites.plLeftTile)
        case .playlistRightTile: return crop(WinampSprites.plRightTile)
        case .playlistCloseButton(let p): return crop(p ? WinampSprites.closeButtonDepressed : WinampSprites.closeButton)
        case .playlistScrollHandle(let p):
            return crop(p ? WinampSprites.plScrollHandleSelected : WinampSprites.plScrollHandle)

        case .playlistMenuBar(let kind):
            switch kind {
            case .add:  return crop(WinampSprites.plAddMenuBar)
            case .rem:  return crop(WinampSprites.plRemoveMenuBar)
            case .sel:  return crop(WinampSprites.plSelectMenuBar)
            case .misc: return crop(WinampSprites.plMiscMenuBar)
            case .list: return crop(WinampSprites.plListMenuBar)
            }

        case .playlistMenuItem(let action, let hl):
            switch action {
            case .addURL:          return crop(WinampSprites.plAddURL(hl))
            case .addDir:          return crop(WinampSprites.plAddDir(hl))
            case .addFile:         return crop(WinampSprites.plAddFile(hl))
            case .removeMisc:      return crop(WinampSprites.plRemoveMisc(hl))
            case .removeAll:       return crop(WinampSprites.plRemoveAll(hl))
            case .crop:            return crop(WinampSprites.plCrop(hl))
            case .removeSelected:  return crop(WinampSprites.plRemoveSelected(hl))
            case .invertSelection: return crop(WinampSprites.plInvertSelection(hl))
            case .selectZero:      return crop(WinampSprites.plSelectZero(hl))
            case .selectAll:       return crop(WinampSprites.plSelectAll(hl))
            case .sortList:        return crop(WinampSprites.plSortList(hl))
            case .fileInfo:        return crop(WinampSprites.plFileInfo(hl))
            case .miscOptions:     return crop(WinampSprites.plMiscOptions(hl))
            case .newList:         return crop(WinampSprites.plNewList(hl))
            case .saveList:        return crop(WinampSprites.plSaveList(hl))
            case .loadList:        return crop(WinampSprites.plLoadList(hl))
            }
        }
    }

    // MARK: Cropping

    private func crop(_ c: WinampSprites.Crop) -> NSImage? {
        guard let sheet = sheet(c.file) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        guard bounds.contains(c.rect) || bounds.intersects(c.rect) else { return nil }
        let clipped = c.rect.intersection(bounds)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0,
              let cropped = sheet.cropping(to: clipped) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: c.rect.width, height: c.rect.height))
    }

    private func sheet(_ file: String) -> CGImage? {
        if let cached = sheetCache[file] { return cached }
        var result: CGImage? = nil
        if let data = entries[file], let rep = NSBitmapImageRep(data: data) {
            result = rep.cgImage
        }
        sheetCache[file] = result
        return result
    }

    // MARK: pledit.txt

    private func parsePlaylistColors(_ text: String) {
        var normal = playlistColors.normalText
        var current = playlistColors.currentText
        var background = playlistColors.background
        var selected = playlistColors.selectedBackground

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[line.startIndex..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard let color = WSZSkin.parseColor(value) else { continue }
            switch key {
            case "normal": normal = color
            case "current": current = color
            case "normalbg": background = color
            case "selectedbg": selected = color
            default: break
            }
        }
        playlistColors = PlaylistColors(normalText: normal, currentText: current,
                                        background: background, selectedBackground: selected)
    }

    /// viscolor.txt: 24 lines of `R,G,B` (with optional `// comment`).
    private func parseVisualizerColors(_ text: String) {
        var colors: [NSColor] = []
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine
            if let comment = line.range(of: "//") { line = String(line[..<comment.lowerBound]) }
            let parts = line.split(separator: ",").compactMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            guard parts.count >= 3 else { continue }
            colors.append(NSColor(srgbRed: CGFloat(parts[0]) / 255, green: CGFloat(parts[1]) / 255,
                                  blue: CGFloat(parts[2]) / 255, alpha: 1))
            if colors.count == 24 { break }
        }
        if colors.count == 24 { visualizerColors = colors }
    }

    /// Read the 19 EQ line colors from eqmain.bmp, or nil to keep the default.
    private func readEQLineColors() -> [NSColor]? {
        guard let (buf, w, h) = eqmainRGBA8() else { return nil }
        return EQLineColorReader.colors(rgba8: buf, width: w, height: h)
    }

    private func readEQPreampLineColor() -> NSColor? {
        guard let (buf, w, h) = eqmainRGBA8() else { return nil }
        return EQLineColorReader.preampLineColor(rgba8: buf, width: w, height: h)
    }

    /// Decodes `eqmain.bmp` into a top-down sRGB RGBA8 buffer, or nil.
    private func eqmainRGBA8() -> (buffer: [UInt8], width: Int, height: Int)? {
        guard let cg = sheet("eqmain.bmp") else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        // Draw INSIDE the closure — raw.baseAddress is only valid there.
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return (buf, w, h)
    }

    static func parseColor(_ string: String) -> NSColor? {
        var hex = string.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                       green: CGFloat((value >> 8) & 0xff) / 255,
                       blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
