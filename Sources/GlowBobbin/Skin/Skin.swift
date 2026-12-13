import AppKit

/// Logical UI sprites the windows draw. Each skin (default or .wsz) vends an
/// NSImage per id, so the view layout code is identical regardless of source.
enum SpriteID: Hashable {
    // Main window
    case main                         // 275x116 base background (no titlebar)
    case titlebar(active: Bool)       // 275x14
    case buttonClose(pressed: Bool)
    case buttonMinimize(pressed: Bool)
    case buttonShade(pressed: Bool)
    case clutterBackground
    case clutterSelected(ClutterButton)

    // Window shade (collapsed) mode
    case mainShadeBackground(active: Bool)
    case shadeRestore(pressed: Bool)
    case shadePositionBackground
    case shadePositionThumb
    case playlistShadeBackground

    // Transport (cbuttons)
    case prev(pressed: Bool)
    case play(pressed: Bool)
    case pause(pressed: Bool)
    case stop(pressed: Bool)
    case next(pressed: Bool)
    case eject(pressed: Bool)

    // Sliders
    case posbarBackground
    case posbarThumb(pressed: Bool)
    case volumeThumb(pressed: Bool)
    case balanceThumb(pressed: Bool)
    case volumeBackground(frame: Int)     // value-based volume track (0...27)
    case balanceBackground(frame: Int)    // value-based balance track (0...27)

    // Toggles
    case shuffle(on: Bool, pressed: Bool)
    case repeatButton(on: Bool, pressed: Bool)
    case eqToggle(on: Bool, pressed: Bool)
    case playlistToggle(on: Bool, pressed: Bool)

    // Status indicators
    case statusPlay
    case statusPause
    case statusStop
    case mono(active: Bool)
    case stereo(active: Bool)

    // Time digits
    case digit(Int)                   // 0...9
    case digitMinus
    case digitBlank

    // Equalizer window
    case eqMain                       // 275x116 base background
    case eqTitlebar(active: Bool)
    case eqThumb(pressed: Bool)
    case eqSliderTrack(frame: Int)    // colored level track behind a band
    case eqOnButton(on: Bool)
    case eqAutoButton(on: Bool)
    case eqPresetsButton
    case eqGraphBackground

    // Playlist window edges
    case playlistTitleActive
    case playlistTitleInactive
    case playlistTopTile(active: Bool)
    case playlistTopLeft(active: Bool)
    case playlistTopRight(active: Bool)
    case playlistBottomLeft
    case playlistBottomRight
    case playlistBottomTile
    case playlistLeftTile
    case playlistRightTile
    case playlistCloseButton(pressed: Bool)
    case playlistScrollHandle(pressed: Bool)

    // Playlist bottom-bar popup menus
    case playlistMenuBar(PlaylistMenuKind)
    case playlistMenuItem(PlaylistMenuAction, highlighted: Bool)
}

enum ClutterButton: CaseIterable {
    case options, alwaysOnTop, fileInfo, doubleSize, visualization
}

/// Colors used to render the playlist track list (from pledit.txt in a .wsz).
struct PlaylistColors {
    var normalText: NSColor
    var currentText: NSColor
    var background: NSColor
    var selectedBackground: NSColor

    static let classic = PlaylistColors(
        normalText: NSColor(srgbRed: 0.0, green: 1.0, blue: 0.0, alpha: 1),
        currentText: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1),
        background: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1),
        selectedBackground: NSColor(srgbRed: 0.0, green: 0.0, blue: 0.78, alpha: 1)
    )
}

/// A source of UI artwork. Implemented by `DefaultSkin` (procedural) and
/// `WSZSkin` (slices classic Winamp skin bitmaps).
protocol Skin: AnyObject {
    var name: String { get }
    var playlistColors: PlaylistColors { get }
    /// 24 colors from `viscolor.txt` (index 0 background, 1 dots, 2…17 the
    /// analyzer gradient where index 2 = TOP of the bar and index 17 = BOTTOM,
    /// per Winamp, 23 peak cap).
    var visualizerColors: [NSColor] { get }
    /// 19 colors for the EQ response line, index 0 = curve bottom (−12 dB) …
    /// index 18 = curve top (+12 dB).
    var eqLineColors: [NSColor] { get }

    /// Color of the horizontal preamp reference line drawn on the EQ graph.
    var eqPreampLineColor: NSColor { get }

    func image(_ id: SpriteID) -> NSImage?

    /// Render a short string in the LCD marquee font (green on transparent for
    /// the default skin; bitmap font for .wsz skins).
    func renderLCDText(_ string: String) -> NSImage

    /// Polygons (base 275×116, top-left origin) whose union is the visible area
    /// for a window/mode, or nil for a rectangular (unshaped) window.
    func regionPolygons(_ section: RegionSection) -> [[CGPoint]]?

    /// The skin's animated cursor for a UI role, or nil (system arrow) if the
    /// skin ships no such cursor file.
    func cursor(_ name: CursorName) -> AnimatedCursor?
}
