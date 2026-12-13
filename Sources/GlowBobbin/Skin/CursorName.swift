/// The 24 cursor roles Winamp actually uses (authoritative: Webamp
/// `cursorSelectors`). Raw value = lowercased `.cur` basename without extension.
/// The 4 dead aliases (volbar/wsclose/wswinbut/wsmin) are intentionally excluded.
enum CursorName: String, CaseIterable {
    // main normal
    case normal, titlebar, close, min, winbut, mainmenu, posbar, volbal, songname
    // main windowshade
    case wsnormal, wsposbar, mmenu
    // equalizer
    case eqnormal, eqtitle, eqclose, eqslid
    // playlist
    case pnormal, ptbar, pclose, pwinbut, pvscroll, psize, pwsnorm, pwssize

    var fileName: String { rawValue + ".cur" }
}
