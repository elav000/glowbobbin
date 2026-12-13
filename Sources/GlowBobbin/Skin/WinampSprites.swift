import CoreGraphics

/// Canonical classic-Winamp sprite coordinates, transcribed from the Webamp
/// reference (`skinSprites.ts`). Coordinates are top-left within each BMP.
enum WinampSprites {

    /// A crop rectangle inside a named BMP sheet.
    struct Crop {
        let file: String      // lowercased bmp filename
        let rect: CGRect
        init(_ file: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            self.file = file
            self.rect = CGRect(x: x, y: y, width: w, height: h)
        }
    }

    // MARK: cbuttons.bmp (transport)
    static let prev = Crop("cbuttons.bmp", 0, 0, 23, 18)
    static let prevActive = Crop("cbuttons.bmp", 0, 18, 23, 18)
    static let play = Crop("cbuttons.bmp", 23, 0, 23, 18)
    static let playActive = Crop("cbuttons.bmp", 23, 18, 23, 18)
    static let pause = Crop("cbuttons.bmp", 46, 0, 23, 18)
    static let pauseActive = Crop("cbuttons.bmp", 46, 18, 23, 18)
    static let stop = Crop("cbuttons.bmp", 69, 0, 23, 18)
    static let stopActive = Crop("cbuttons.bmp", 69, 18, 23, 18)
    static let next = Crop("cbuttons.bmp", 92, 0, 23, 18)
    static let nextActive = Crop("cbuttons.bmp", 92, 18, 22, 18)
    static let eject = Crop("cbuttons.bmp", 114, 0, 22, 16)
    static let ejectActive = Crop("cbuttons.bmp", 114, 16, 22, 16)

    // MARK: main.bmp
    static let mainBackground = Crop("main.bmp", 0, 0, 275, 116)

    // MARK: titlebar.bmp
    static let titleBar = Crop("titlebar.bmp", 27, 15, 275, 14)
    static let titleBarSelected = Crop("titlebar.bmp", 27, 0, 275, 14)
    static let minimizeButton = Crop("titlebar.bmp", 9, 0, 9, 9)
    static let minimizeButtonDepressed = Crop("titlebar.bmp", 9, 9, 9, 9)
    static let closeButton = Crop("titlebar.bmp", 18, 0, 9, 9)
    static let closeButtonDepressed = Crop("titlebar.bmp", 18, 9, 9, 9)
    static let shadeButton = Crop("titlebar.bmp", 0, 18, 9, 9)
    static let shadeButtonDepressed = Crop("titlebar.bmp", 9, 18, 9, 9)
    static let clutterBackground = Crop("titlebar.bmp", 304, 0, 8, 43)
    static let clutterOSelected = Crop("titlebar.bmp", 304, 47, 8, 8)
    static let clutterASelected = Crop("titlebar.bmp", 312, 55, 8, 7)
    static let clutterISelected = Crop("titlebar.bmp", 320, 62, 8, 7)
    static let clutterDSelected = Crop("titlebar.bmp", 328, 69, 8, 8)
    static let clutterVSelected = Crop("titlebar.bmp", 336, 77, 8, 7)
    static let shadeBackground = Crop("titlebar.bmp", 27, 42, 275, 14)
    static let shadeBackgroundSelected = Crop("titlebar.bmp", 27, 29, 275, 14)
    static let shadeRestoreButton = Crop("titlebar.bmp", 0, 27, 9, 9)
    static let shadeRestoreButtonDepressed = Crop("titlebar.bmp", 9, 27, 9, 9)
    static let shadePositionBackground = Crop("titlebar.bmp", 0, 36, 17, 7)
    static let shadePositionThumb = Crop("titlebar.bmp", 20, 36, 3, 7)

    // MARK: posbar.bmp
    static let posBackground = Crop("posbar.bmp", 0, 0, 248, 10)
    static let posThumb = Crop("posbar.bmp", 248, 0, 29, 10)
    static let posThumbSelected = Crop("posbar.bmp", 278, 0, 29, 10)

    // MARK: volume.bmp (background is 68x420: 28 value frames of 68x15)
    static let volumeThumb = Crop("volume.bmp", 15, 422, 14, 11)
    static let volumeThumbSelected = Crop("volume.bmp", 0, 422, 14, 11)
    static func volumeBackground(frame: Int) -> Crop {
        Crop("volume.bmp", 0, CGFloat(max(0, min(27, frame))) * 15, 68, 13)
    }

    // MARK: balance.bmp (28 value frames of 38x15 starting x=9)
    static let balanceThumb = Crop("balance.bmp", 15, 422, 14, 11)
    static let balanceThumbSelected = Crop("balance.bmp", 0, 422, 14, 11)
    static func balanceBackground(frame: Int) -> Crop {
        Crop("balance.bmp", 9, CGFloat(max(0, min(27, frame))) * 15, 38, 13)
    }

    // MARK: shufrep.bmp
    static let shuffle = Crop("shufrep.bmp", 28, 0, 47, 15)
    static let shuffleDepressed = Crop("shufrep.bmp", 28, 15, 47, 15)
    static let shuffleSelected = Crop("shufrep.bmp", 28, 30, 47, 15)
    static let shuffleSelectedDepressed = Crop("shufrep.bmp", 28, 45, 47, 15)
    static let repeatOff = Crop("shufrep.bmp", 0, 0, 28, 15)
    static let repeatDepressed = Crop("shufrep.bmp", 0, 15, 28, 15)
    static let repeatSelected = Crop("shufrep.bmp", 0, 30, 28, 15)
    static let repeatSelectedDepressed = Crop("shufrep.bmp", 0, 45, 28, 15)
    static let eqButton = Crop("shufrep.bmp", 0, 61, 23, 12)
    static let eqButtonSelected = Crop("shufrep.bmp", 0, 73, 23, 12)
    static let eqButtonDepressed = Crop("shufrep.bmp", 46, 61, 23, 12)
    static let eqButtonDepressedSelected = Crop("shufrep.bmp", 46, 73, 23, 12)
    static let plButton = Crop("shufrep.bmp", 23, 61, 23, 12)
    static let plButtonSelected = Crop("shufrep.bmp", 23, 73, 23, 12)
    static let plButtonDepressed = Crop("shufrep.bmp", 69, 61, 23, 12)
    static let plButtonDepressedSelected = Crop("shufrep.bmp", 69, 73, 23, 12)

    // MARK: monoster.bmp
    static let stereo = Crop("monoster.bmp", 0, 12, 29, 12)
    static let stereoSelected = Crop("monoster.bmp", 0, 0, 29, 12)
    static let mono = Crop("monoster.bmp", 29, 12, 27, 12)
    static let monoSelected = Crop("monoster.bmp", 29, 0, 27, 12)

    // MARK: playpaus.bmp
    static let statusPlaying = Crop("playpaus.bmp", 0, 0, 9, 9)
    static let statusPaused = Crop("playpaus.bmp", 9, 0, 9, 9)
    static let statusStopped = Crop("playpaus.bmp", 18, 0, 9, 9)

    // MARK: numbers.bmp (digits 9x13, x = n*9)
    static func digit(_ n: Int) -> Crop { Crop("numbers.bmp", CGFloat(n) * 9, 0, 9, 13) }
    // Extended digit sheet: same 0-9 layout, used when a skin ships only nums_ex.bmp.
    static func digitEx(_ n: Int) -> Crop { Crop("nums_ex.bmp", CGFloat(n) * 9, 0, 9, 13) }
    static let minusSign = Crop("numbers.bmp", 20, 6, 5, 1)
    static let minusSignEx = Crop("nums_ex.bmp", 99, 0, 9, 13)

    // MARK: pledit.bmp (playlist frame)
    static let plTitleTile = Crop("pledit.bmp", 127, 21, 25, 20)
    static let plTitleTileSelected = Crop("pledit.bmp", 127, 0, 25, 20)
    static let plTopLeft = Crop("pledit.bmp", 0, 21, 25, 20)
    static let plTopLeftSelected = Crop("pledit.bmp", 0, 0, 25, 20)
    static let plTitleBar = Crop("pledit.bmp", 26, 21, 100, 20)
    static let plTitleBarSelected = Crop("pledit.bmp", 26, 0, 100, 20)
    static let plTopRight = Crop("pledit.bmp", 153, 21, 25, 20)
    static let plTopRightSelected = Crop("pledit.bmp", 153, 0, 25, 20)
    static let plLeftTile = Crop("pledit.bmp", 0, 42, 12, 29)
    static let plRightTile = Crop("pledit.bmp", 31, 42, 20, 29)
    static let plBottomTile = Crop("pledit.bmp", 179, 0, 25, 38)
    static let plBottomLeft = Crop("pledit.bmp", 0, 72, 125, 38)
    static let plBottomRight = Crop("pledit.bmp", 126, 72, 150, 38)
    static let plShadeBackground = Crop("pledit.bmp", 72, 57, 25, 14)
    static let plShadeLeft = Crop("pledit.bmp", 72, 42, 25, 14)
    static let plShadeRight = Crop("pledit.bmp", 99, 42, 50, 14)
    static let plScrollHandle = Crop("pledit.bmp", 52, 53, 8, 18)
    static let plScrollHandleSelected = Crop("pledit.bmp", 61, 53, 8, 18)

    // MARK: pledit.bmp (bottom-bar popup menus)
    // Item tiles are 22x18; the highlighted variant sits 23px to the right of
    // the normal one. The 3px accent bars run the full height of each menu.
    private static func plMenuItem(_ x: CGFloat, _ y: CGFloat, highlighted: Bool) -> Crop {
        Crop("pledit.bmp", highlighted ? x + 23 : x, y, 22, 18)
    }

    static func plAddURL(_ hl: Bool) -> Crop { plMenuItem(0, 111, highlighted: hl) }
    static func plAddDir(_ hl: Bool) -> Crop { plMenuItem(0, 130, highlighted: hl) }
    static func plAddFile(_ hl: Bool) -> Crop { plMenuItem(0, 149, highlighted: hl) }

    static func plRemoveAll(_ hl: Bool) -> Crop { plMenuItem(54, 111, highlighted: hl) }
    static func plCrop(_ hl: Bool) -> Crop { plMenuItem(54, 130, highlighted: hl) }
    static func plRemoveSelected(_ hl: Bool) -> Crop { plMenuItem(54, 149, highlighted: hl) }
    static func plRemoveMisc(_ hl: Bool) -> Crop { plMenuItem(54, 168, highlighted: hl) }

    static func plInvertSelection(_ hl: Bool) -> Crop { plMenuItem(104, 111, highlighted: hl) }
    static func plSelectZero(_ hl: Bool) -> Crop { plMenuItem(104, 130, highlighted: hl) }
    static func plSelectAll(_ hl: Bool) -> Crop { plMenuItem(104, 149, highlighted: hl) }

    static func plSortList(_ hl: Bool) -> Crop { plMenuItem(154, 111, highlighted: hl) }
    static func plFileInfo(_ hl: Bool) -> Crop { plMenuItem(154, 130, highlighted: hl) }
    static func plMiscOptions(_ hl: Bool) -> Crop { plMenuItem(154, 149, highlighted: hl) }

    static func plNewList(_ hl: Bool) -> Crop { plMenuItem(204, 111, highlighted: hl) }
    static func plSaveList(_ hl: Bool) -> Crop { plMenuItem(204, 130, highlighted: hl) }
    static func plLoadList(_ hl: Bool) -> Crop { plMenuItem(204, 149, highlighted: hl) }

    static let plAddMenuBar = Crop("pledit.bmp", 48, 111, 3, 54)
    static let plRemoveMenuBar = Crop("pledit.bmp", 100, 111, 3, 72)
    static let plSelectMenuBar = Crop("pledit.bmp", 150, 111, 3, 54)
    static let plMiscMenuBar = Crop("pledit.bmp", 200, 111, 3, 54)
    static let plListMenuBar = Crop("pledit.bmp", 250, 111, 3, 54)

    // MARK: eqmain.bmp
    static let eqBackground = Crop("eqmain.bmp", 0, 0, 275, 116)
    static let eqTitleBar = Crop("eqmain.bmp", 0, 149, 275, 14)
    static let eqTitleBarSelected = Crop("eqmain.bmp", 0, 134, 275, 14)
    static let eqSliderThumb = Crop("eqmain.bmp", 0, 164, 11, 11)
    static let eqSliderThumbSelected = Crop("eqmain.bmp", 0, 176, 11, 11)
    static let eqCloseButton = Crop("eqmain.bmp", 0, 116, 9, 9)
    static let eqOnButton = Crop("eqmain.bmp", 10, 119, 26, 12)
    static let eqOnButtonSelected = Crop("eqmain.bmp", 69, 119, 26, 12)
    static let eqAutoButton = Crop("eqmain.bmp", 36, 119, 32, 12)
    static let eqAutoButtonSelected = Crop("eqmain.bmp", 95, 119, 32, 12)
    static let eqPresetsButton = Crop("eqmain.bmp", 224, 164, 44, 12)
    /// Backdrop for the 113x19 response-curve panel. Skins draw their own
    /// grid/artwork here, so it must be blitted before the curve.
    static let eqGraphBackground = Crop("eqmain.bmp", 0, 294, 113, 19)

    /// EQ_SLIDER_BACKGROUND is a 209x129 sheet at (13,164) holding 28 track
    /// frames (14 per row) of 15x63; `frame` 0..27 picks the level line height.
    static func eqSliderBackground(frame: Int) -> Crop {
        let f = max(0, min(27, frame))
        let x = 13 + CGFloat(f % 14) * 15
        let y = 164 + CGFloat(f / 14) * 65
        return Crop("eqmain.bmp", x, y, 14, 63)
    }

    // MARK: text.bmp bitmap font (each glyph 5x6)
    static let charWidth: CGFloat = 5
    static let charHeight: CGFloat = 6

    /// Glyph position as (row, col) inside text.bmp; pixel rect is
    /// (col*5, row*6, 5, 6).
    static let fontLookup: [Character: (row: Int, col: Int)] = {
        var map: [Character: (Int, Int)] = [:]
        let rowA = "abcdefghijklmnopqrstuvwxyz"
        for (i, ch) in rowA.enumerated() { map[ch] = (0, i) }
        map["\""] = (0, 26); map["@"] = (0, 27); map[" "] = (0, 30)

        let digits = "0123456789"
        for (i, ch) in digits.enumerated() { map[ch] = (1, i) }
        // (1,10) is the ellipsis glyph
        map["."] = (1, 11); map[":"] = (1, 12); map["("] = (1, 13); map[")"] = (1, 14)
        map["-"] = (1, 15); map["'"] = (1, 16); map["!"] = (1, 17); map["_"] = (1, 18)
        map["+"] = (1, 19); map["\\"] = (1, 20); map["/"] = (1, 21); map["["] = (1, 22)
        map["]"] = (1, 23); map["^"] = (1, 24); map["&"] = (1, 25); map["%"] = (1, 26)
        map[","] = (1, 27); map["="] = (1, 28); map["$"] = (1, 29); map["#"] = (1, 30)

        map["?"] = (2, 3); map["*"] = (2, 4)
        map["<"] = (1, 22); map[">"] = (1, 23); map["{"] = (1, 22); map["}"] = (1, 23)
        return map
    }()

    static func fontCrop(for ch: Character) -> Crop {
        let pos = fontLookup[ch] ?? fontLookup[" "]!
        return Crop("text.bmp", CGFloat(pos.col) * charWidth, CGFloat(pos.row) * charHeight,
                    charWidth, charHeight)
    }
}
