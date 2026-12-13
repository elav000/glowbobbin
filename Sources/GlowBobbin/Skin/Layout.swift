import Foundation
import CoreGraphics

/// Canonical Winamp control geometry, expressed in top-left coordinates
/// (the skin windows use flipped views so these map 1:1 to draw rects).
enum Layout {
    // Main window
    static let mainSize = CGSize(width: 275, height: 116)

    static let titlebar = CGRect(x: 0, y: 0, width: 275, height: 14)
    static let closeButton = CGRect(x: 264, y: 3, width: 9, height: 9)
    static let shadeButton = CGRect(x: 254, y: 3, width: 9, height: 9)
    static let minimizeButton = CGRect(x: 244, y: 3, width: 9, height: 9)
    static let clutterBar = CGRect(x: 10, y: 22, width: 8, height: 43)
    static func clutterButton(_ button: ClutterButton) -> CGRect {
        let (offset, height): (CGFloat, CGFloat)
        switch button {
        case .options:       (offset, height) = (3, 8)
        case .alwaysOnTop:   (offset, height) = (11, 7)
        case .fileInfo:      (offset, height) = (18, 7)
        case .doubleSize:    (offset, height) = (25, 8)
        case .visualization: (offset, height) = (33, 7)
        }
        return CGRect(x: clutterBar.minX, y: clutterBar.minY + offset,
                      width: clutterBar.width, height: height)
    }
    static func clutterButton(at point: CGPoint) -> ClutterButton? {
        ClutterButton.allCases.first { clutterButton($0).contains(point) }
    }

    // Window shade (collapsed) mode: a 275x14 strip.
    static let shadeHeight: CGFloat = 14
    static let mainShadeTitle = CGRect(x: 6, y: 4, width: 148, height: 7)
    static let mainShadeTime = CGRect(x: 157, y: 4, width: 27, height: 7)
    static let mainShadePosBar = CGRect(x: 188, y: 4, width: 50, height: 7)
    static let shadeMinimizeButton = CGRect(x: 244, y: 3, width: 9, height: 9)
    static let shadeRestoreButton = CGRect(x: 254, y: 3, width: 9, height: 9)
    static let shadeCloseButton = CGRect(x: 264, y: 3, width: 9, height: 9)

    // Status + time display
    static let statusIndicator = CGRect(x: 24, y: 28, width: 9, height: 9)
    static let digitSize = CGSize(width: 9, height: 13)
    /// x positions for the four time digits (MM:SS); colon lives in background.
    static let digitX: [CGFloat] = [48, 60, 78, 90]
    static let digitY: CGFloat = 26
    static let timeArea = CGRect(x: 36, y: 25, width: 67, height: 15)
    static let colonRect = CGRect(x: 71, y: 28, width: 5, height: 9)

    /// Spectrum-analyzer visualization area in the main window.
    static let visArea = CGRect(x: 24, y: 43, width: 76, height: 16)

    // Marquee + info text
    static let songTitle = CGRect(x: 111, y: 27, width: 152, height: 7)
    static let kbps = CGRect(x: 111, y: 43, width: 15, height: 7)
    static let khz = CGRect(x: 156, y: 43, width: 10, height: 7)
    static let mono = CGRect(x: 212, y: 41, width: 29, height: 12)
    static let stereo = CGRect(x: 239, y: 41, width: 29, height: 12)

    // Sliders
    static let volumeBar = CGRect(x: 107, y: 57, width: 68, height: 13)
    static let volumeThumb = CGSize(width: 14, height: 11)
    static let balanceBar = CGRect(x: 177, y: 57, width: 38, height: 13)
    static let posBar = CGRect(x: 16, y: 72, width: 248, height: 10)
    static let posThumb = CGSize(width: 29, height: 10)

    // EQ / Playlist toggle buttons
    static let eqToggleButton = CGRect(x: 219, y: 58, width: 23, height: 12)
    static let playlistToggleButton = CGRect(x: 242, y: 58, width: 23, height: 12)

    // Transport
    static let prevButton = CGRect(x: 16, y: 88, width: 23, height: 18)
    static let playButton = CGRect(x: 39, y: 88, width: 23, height: 18)
    static let pauseButton = CGRect(x: 62, y: 88, width: 23, height: 18)
    static let stopButton = CGRect(x: 85, y: 88, width: 23, height: 18)
    static let nextButton = CGRect(x: 108, y: 88, width: 22, height: 18)
    static let ejectButton = CGRect(x: 136, y: 89, width: 22, height: 16)
    static let shuffleButton = CGRect(x: 164, y: 89, width: 47, height: 15)
    static let repeatButton = CGRect(x: 210, y: 89, width: 28, height: 15)

    // Equalizer window
    static let eqSize = CGSize(width: 275, height: 116)
    static let eqTitlebar = CGRect(x: 0, y: 0, width: 275, height: 14)
    static let eqCloseButton = CGRect(x: 264, y: 3, width: 9, height: 9)
    static let eqOnButton = CGRect(x: 14, y: 18, width: 26, height: 12)
    static let eqAutoButton = CGRect(x: 40, y: 18, width: 32, height: 12)
    static let eqPresetsButton = CGRect(x: 217, y: 18, width: 44, height: 12)
    // Preamp + 10 band sliders: 15px-wide track cells, thumb 11x11.
    static let eqBandTop: CGFloat = 38
    static let eqBandBackgroundSize = CGSize(width: 14, height: 63)
    static let eqThumbSize = CGSize(width: 11, height: 11)
    static let eqPreampX: CGFloat = 21
    static let eqBandX: [CGFloat] = [78, 96, 114, 132, 150, 168, 186, 204, 222, 240]
    /// Center (flat / 0 dB) frame of EQ_SLIDER_BACKGROUND.
    static let eqCenterFrame = 14

    // Playlist window
    static let playlistWidth: CGFloat = 275
    static let playlistDefaultHeight: CGFloat = 232
    static let playlistTitleHeight: CGFloat = 20
    static let playlistBottomHeight: CGFloat = 38
    static let playlistBorder: CGFloat = 12
    /// Winamp's right tile is 20px (it houses the scrollbar), unlike the 12px
    /// left tile — the track list must stop clear of it.
    static let playlistRightBorder: CGFloat = 20
    static let playlistRowHeight: CGFloat = 13
    /// Close button hugs the top-right corner, so it must track the window
    /// width once the playlist is resizable (11px right inset = 275 - 264).
    static func playlistCloseButton(width: CGFloat) -> CGRect {
        CGRect(x: width - 11, y: 3, width: 9, height: 9)
    }

    // Resizable playlist (authentic Winamp grid: 25px wide / 29px tall tiles)
    static let playlistMinWidth: CGFloat = 275
    static let playlistMinHeight: CGFloat = 116
    static let playlistWidthStep: CGFloat = 25
    static let playlistHeightStep: CGFloat = 29
    static let playlistResizeGripSize: CGFloat = 15
}
