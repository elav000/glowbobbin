import XCTest
@testable import GlowBobbin

final class PlaylistTests: XCTestCase {
    private func track(_ name: String) -> Track {
        Track(url: URL(fileURLWithPath: "/tmp/\(name).mp3"))
    }

    func testReplaceSetsCurrentToFirst() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        XCTAssertEqual(pl.count, 2)
        XCTAssertEqual(pl.currentIndex, 0)
    }

    func testAppendToEmptySetsCurrent() {
        let pl = Playlist()
        pl.append([track("a")])
        XCTAssertEqual(pl.currentIndex, 0)
    }

    func testInsertBeforeCurrentShiftsCurrentIndex() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])   // current = 0 (a)
        pl.setCurrent(1)                              // current = b
        let b = pl.currentTrack
        pl.insert([track("x")], at: 0)               // x, a, b
        XCTAssertEqual(pl.tracks.map { $0.url!.lastPathComponent }, ["x.mp3", "a.mp3", "b.mp3"])
        XCTAssertTrue(pl.currentTrack === b)         // still b, index shifted to 2
        XCTAssertEqual(pl.currentIndex, 2)
    }

    func testInsertClampsIndex() {
        let pl = Playlist()
        pl.replace(with: [track("a")])
        pl.insert([track("z")], at: 99)              // clamps to end
        XCTAssertEqual(pl.tracks.map { $0.url!.lastPathComponent }, ["a.mp3", "z.mp3"])
    }

    func testAdvanceStopsAtEndWithoutLoop() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        XCTAssertNotNil(pl.advance(loop: false))     // -> b
        XCTAssertNil(pl.advance(loop: false))        // past end
        XCTAssertEqual(pl.currentIndex, 1)
    }

    func testAdvanceWrapsWithLoop() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        pl.advance(loop: true)                       // -> b
        pl.advance(loop: true)                       // wraps -> a
        XCTAssertEqual(pl.currentIndex, 0)
    }

    func testPreviousWrapsWithLoop() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b")])
        pl.previous(loop: true)                      // wraps -> b
        XCTAssertEqual(pl.currentIndex, 1)
    }

    func testRemoveBeforeCurrentShiftsIndex() {
        let pl = Playlist()
        pl.replace(with: [track("a"), track("b"), track("c")])
        pl.setCurrent(2)
        pl.removeTrack(at: 0)
        XCTAssertEqual(pl.currentIndex, 1)
        XCTAssertEqual(pl.currentTrack?.displayTitle, "c")
    }

    func testRandomIndexExcludesCurrent() {
        let pl = Playlist()
        pl.replace(with: (0..<5).map { track("t\($0)") })
        for _ in 0..<50 {
            let idx = pl.randomIndex(excluding: 2)
            XCTAssertNotEqual(idx, 2)
        }
    }
}

final class TrackTests: XCTestCase {
    func testFilenameFallback() {
        let t = Track(url: URL(fileURLWithPath: "/music/Song Name.mp3"))
        XCTAssertEqual(t.displayTitle, "Song Name")
    }

    func testExplicitTitleWins() {
        let t = Track(url: URL(fileURLWithPath: "/music/file.mp3"), title: "Playlist Title")
        t.applyMetadata(artist: "Artist", title: "Tagged", duration: nil)
        XCTAssertEqual(t.displayTitle, "Playlist Title")
    }

    func testArtistTitleFromTags() {
        let t = Track(url: URL(fileURLWithPath: "/music/file.mp3"))
        t.applyMetadata(artist: "Boards of Canada", title: "Roygbiv", duration: 100)
        XCTAssertEqual(t.displayTitle, "Boards of Canada - Roygbiv")
        XCTAssertEqual(t.duration, 100)
    }

    func testTitleOnlyFromTags() {
        let t = Track(url: URL(fileURLWithPath: "/music/file.mp3"))
        t.applyMetadata(artist: nil, title: "Just Title", duration: nil)
        XCTAssertEqual(t.displayTitle, "Just Title")
    }
}

final class PlaylistImporterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("glowbobbin-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func touch(_ name: String) {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data("x".utf8))
    }

    func testScanFolderFiltersAndSorts() {
        touch("2.mp3"); touch("1.wav"); touch("notes.txt"); touch("cover.jpg")
        let tracks = PlaylistImporter.scanFolder(dir)
        XCTAssertEqual(tracks.count, 2)   // only audio
        XCTAssertEqual(tracks.map { $0.url!.lastPathComponent }, ["1.wav", "2.mp3"])
    }

    func testParseM3UWithExtInf() throws {
        touch("a.mp3"); touch("b.mp3")
        let m3u = "#EXTM3U\n#EXTINF:123,Cool Artist - Cool Song\na.mp3\nb.mp3\n"
        let url = dir.appendingPathComponent("list.m3u")
        try m3u.write(to: url, atomically: true, encoding: .utf8)
        let tracks = PlaylistImporter.parseM3U(url)
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].displayTitle, "Cool Artist - Cool Song")
        XCTAssertEqual(tracks[1].url!.lastPathComponent, "b.mp3")
    }

    func testParsePLS() throws {
        touch("a.mp3"); touch("b.mp3")
        let pls = "[playlist]\nFile1=a.mp3\nTitle1=First\nFile2=b.mp3\nTitle2=Second\n"
        let url = dir.appendingPathComponent("list.pls")
        try pls.write(to: url, atomically: true, encoding: .utf8)
        let tracks = PlaylistImporter.parsePLS(url)
        XCTAssertEqual(tracks.count, 2)
        XCTAssertEqual(tracks[0].displayTitle, "First")
        XCTAssertEqual(tracks[1].displayTitle, "Second")
    }
}

final class EQTests: XCTestCase {
    func testBuiltInPresetsAreValid() {
        XCTAssertTrue(EQPreset.builtIns.contains { $0.name == "Flat" })
        for preset in EQPreset.builtIns {
            XCTAssertEqual(preset.bands.count, 10, "\(preset.name) must have 10 bands")
            for gain in preset.bands {
                XCTAssertGreaterThanOrEqual(gain, -12)
                XCTAssertLessThanOrEqual(gain, 12)
            }
        }
    }

    func testEQStoreRoundTrip() {
        let suite = UserDefaults(suiteName: "glowbobbin-test-\(UUID().uuidString)")!
        let previous = EQStore.defaults
        EQStore.defaults = suite
        defer { EQStore.defaults = previous }

        let state = EQStore.State(enabled: false, auto: true, preamp: 4,
                                  bands: [1, 2, 3, 4, 5, -1, -2, -3, -4, -5])
        EQStore.saveState(state)
        let restored = EQStore.loadState()
        XCTAssertEqual(restored?.enabled, false)
        XCTAssertEqual(restored?.auto, true)
        XCTAssertEqual(restored?.preamp, 4)
        XCTAssertEqual(restored?.bands, state.bands)

        EQStore.saveUserPreset(name: "Mine", bands: state.bands)
        XCTAssertEqual(EQStore.loadUserPresets().map { $0.name }, ["Mine"])
        EQStore.deleteUserPreset(name: "Mine")
        XCTAssertTrue(EQStore.loadUserPresets().isEmpty)
    }
}

final class EQSplineTests: XCTestCase {
    func testPassesThroughSamplePoints() {
        let xs: [Double] = [0, 12, 24, 36, 48, 60, 72, 84, 96, 108]
        let ys: [Double] = [0, 3, 6, 9, 12, 15, 12, 9, 6, 3]
        let all = EQSpline.interpolate(xs: xs, ys: ys)
        XCTAssertEqual(all.count, 109)                    // 0...108 inclusive
        for (i, x) in xs.enumerated() {
            XCTAssertEqual(all[Int(x)], ys[i], accuracy: 1e-6,
                           "spline must interpolate sample point \(i)")
        }
    }

    func testFlatInputStaysFlat() {
        let xs: [Double] = [0, 12, 24, 36, 48, 60, 72, 84, 96, 108]
        let ys = [Double](repeating: 9, count: xs.count)
        let all = EQSpline.interpolate(xs: xs, ys: ys)
        for y in all { XCTAssertEqual(y, 9, accuracy: 1e-6) }
    }
}

final class SkinStoreTests: XCTestCase {
    private func withTempDefaults(_ body: () -> Void) {
        let suite = UserDefaults(suiteName: "glowbobbin-skin-test-\(UUID().uuidString)")!
        let previous = SkinStore.defaults
        SkinStore.defaults = suite
        defer { SkinStore.defaults = previous }
        body()
    }

    func testStartsEmpty() {
        withTempDefaults {
            XCTAssertNil(SkinStore.loadPath())
        }
    }

    func testSaveAndLoadRoundTrip() {
        withTempDefaults {
            SkinStore.savePath("/skins/base_2.91.wsz")
            XCTAssertEqual(SkinStore.loadPath(), "/skins/base_2.91.wsz")
        }
    }

    func testClearForgetsPath() {
        withTempDefaults {
            SkinStore.savePath("/skins/x.wsz")
            SkinStore.clear()
            XCTAssertNil(SkinStore.loadPath())
        }
    }

    func testSaveOverwrites() {
        withTempDefaults {
            SkinStore.savePath("/skins/a.wsz")
            SkinStore.savePath("/skins/b.wsz")
            XCTAssertEqual(SkinStore.loadPath(), "/skins/b.wsz")
        }
    }
}

final class PlaylistGeometryTests: XCTestCase {
    func testClampsBelowMinimumUpToMinimum() {
        let s = PlaylistGeometry.snappedSize(width: 100, height: 50)
        XCTAssertEqual(s.width, 275)
        XCTAssertEqual(s.height, 116)
    }

    func testOnGridValuesUnchanged() {
        let s = PlaylistGeometry.snappedSize(width: 300, height: 232)
        XCTAssertEqual(s.width, 300)   // 275 + 25
        XCTAssertEqual(s.height, 232)  // 116 + 4*29
    }

    func testRoundsToNearestStep() {
        // width: +12 rounds down to 275, +13 rounds up to 300
        XCTAssertEqual(PlaylistGeometry.snappedSize(width: 287, height: 116).width, 275)
        XCTAssertEqual(PlaylistGeometry.snappedSize(width: 288, height: 116).width, 300)
        // height: +14 rounds down to 232, +15 rounds up to 261
        XCTAssertEqual(PlaylistGeometry.snappedSize(width: 275, height: 246).height, 232)
        XCTAssertEqual(PlaylistGeometry.snappedSize(width: 275, height: 247).height, 261)
    }

    func testLargeValuesSnap() {
        let s = PlaylistGeometry.snappedSize(width: 600, height: 600)
        XCTAssertEqual(s.width, 600)   // 275 + 13*25 = 600
        XCTAssertEqual(s.height, 609)  // 116 + 17*29 = 609 (nearest to 600)
    }

    func testCloseButtonTracksRightEdge() {
        // At the default width the rect matches the old fixed position (x=264),
        // so no regression; when the window is wider it hugs the right edge.
        XCTAssertEqual(Layout.playlistCloseButton(width: 275).minX, 264)
        XCTAssertEqual(Layout.playlistCloseButton(width: 400).minX, 389)
        // Right inset (gap from the window's right edge) stays constant.
        XCTAssertEqual(275 - Layout.playlistCloseButton(width: 275).maxX,
                       400 - Layout.playlistCloseButton(width: 400).maxX)
    }
}

final class PlaylistSkinKeyTests: XCTestCase {
    func testDefaultSkinKey() {
        XCTAssertEqual(PlaylistSkinKey.key(forSkinURL: nil), "default")
    }
    func testWSZKeyIsFilename() {
        let url = URL(fileURLWithPath: "/Users/x/skins/base_2.91.wsz")
        XCTAssertEqual(PlaylistSkinKey.key(forSkinURL: url), "base_2.91.wsz")
    }
    func testDefaultSentinelCannotCollideWithWSZ() {
        // lastPathComponent of a .wsz always ends in ".wsz", never "default".
        let url = URL(fileURLWithPath: "/skins/default.wsz")
        XCTAssertNotEqual(PlaylistSkinKey.key(forSkinURL: url), "default")
    }
}

final class PlaylistSizeStoreTests: XCTestCase {
    private func withTempDefaults(_ body: () -> Void) {
        let suite = UserDefaults(suiteName: "glowbobbin-plsize-\(UUID().uuidString)")!
        let previous = PlaylistSizeStore.defaults
        PlaylistSizeStore.defaults = suite
        defer { PlaylistSizeStore.defaults = previous }
        body()
    }

    func testPerSkinRoundTripIsIndependent() {
        withTempDefaults {
            PlaylistSizeStore.saveSize(CGSize(width: 300, height: 261), forSkin: "a.wsz")
            PlaylistSizeStore.saveSize(CGSize(width: 350, height: 319), forSkin: "b.wsz")
            XCTAssertEqual(PlaylistSizeStore.loadSize(forSkin: "a.wsz"), CGSize(width: 300, height: 261))
            XCTAssertEqual(PlaylistSizeStore.loadSize(forSkin: "b.wsz"), CGSize(width: 350, height: 319))
        }
    }

    func testDefaultKeyIndependent() {
        withTempDefaults {
            XCTAssertNil(PlaylistSizeStore.loadSize(forSkin: "default"))
            PlaylistSizeStore.saveSize(CGSize(width: 275, height: 290), forSkin: "default")
            XCTAssertEqual(PlaylistSizeStore.loadSize(forSkin: "default"), CGSize(width: 275, height: 290))
            XCTAssertNil(PlaylistSizeStore.loadSize(forSkin: "a.wsz"))
        }
    }

    func testClearOnlyAffectsOneKey() {
        withTempDefaults {
            PlaylistSizeStore.saveSize(CGSize(width: 300, height: 261), forSkin: "a.wsz")
            PlaylistSizeStore.saveSize(CGSize(width: 350, height: 319), forSkin: "b.wsz")
            PlaylistSizeStore.clear(forSkin: "a.wsz")
            XCTAssertNil(PlaylistSizeStore.loadSize(forSkin: "a.wsz"))
            XCTAssertEqual(PlaylistSizeStore.loadSize(forSkin: "b.wsz"), CGSize(width: 350, height: 319))
        }
    }

    func testNonPositiveIsNil() {
        withTempDefaults {
            PlaylistSizeStore.defaults.set(0, forKey: "glowbobbin.playlist.size.a.wsz.width")
            PlaylistSizeStore.defaults.set(261, forKey: "glowbobbin.playlist.size.a.wsz.height")
            XCTAssertNil(PlaylistSizeStore.loadSize(forSkin: "a.wsz"))
        }
    }
}

final class PlaylistSelectionTests: XCTestCase {
   func testSelectSingleReplacesAndSetsAnchor() {
       var s = PlaylistSelection()
       s.selectSingle(3)
       XCTAssertEqual(s.indices, [3])
       XCTAssertEqual(s.anchor, 3)
       s.selectSingle(5)
       XCTAssertEqual(s.indices, [5])
       XCTAssertEqual(s.anchor, 5)
   }

   func testSelectRangeFromAnchorInclusive() {
       var s = PlaylistSelection()
       s.selectSingle(2)
       s.selectRange(to: 5)
       XCTAssertEqual(s.indices, [2, 3, 4, 5])
       XCTAssertEqual(s.anchor, 2)          // anchor unchanged by range
       s.selectRange(to: 0)                 // range works downward too
       XCTAssertEqual(s.indices, [0, 1, 2])
   }

   func testToggleAddsRemovesAndSetsAnchor() {
       var s = PlaylistSelection()
       s.selectSingle(1)
       s.toggle(4)
       XCTAssertEqual(s.indices, [1, 4])
       XCTAssertEqual(s.anchor, 4)
       s.toggle(4)
       XCTAssertEqual(s.indices, [1])
   }

   func testSelectAllNoneInvert() {
       var s = PlaylistSelection()
       s.selectAll(count: 3)
       XCTAssertEqual(s.indices, [0, 1, 2])
       s.selectNone()
       XCTAssertTrue(s.indices.isEmpty)
       XCTAssertNil(s.anchor)
       s.selectSingle(1)
       s.invert(count: 3)
       XCTAssertEqual(s.indices, [0, 2])
   }

   func testRemovedShiftsSurvivorsAndDropsAnchor() {
       var s = PlaylistSelection()
       s.selectSingle(5); s.toggle(2); s.toggle(8)   // {2,5,8}, anchor 8
       s.removed(IndexSet([3, 5]), newCount: 7)      // remove indices 3 and 5
       // 2 stays 2 (0 removed below); 5 removed; 8 -> 8 - 2 = 6
       XCTAssertEqual(s.indices, [2, 6])
       XCTAssertEqual(s.anchor, 6)                    // anchor 8 shifted down by 2
       s.selectSingle(4)
       s.removed(IndexSet([4]), newCount: 6)
       XCTAssertNil(s.anchor)                         // anchor was removed
   }
}

final class PlaylistOpsTests: XCTestCase {
   private func track(_ name: String) -> Track {
       Track(url: URL(fileURLWithPath: "/m/\(name).mp3"), title: name)
   }

   func testRemoveTracksKeepsPlayingTrackByIdentity() {
       let pl = Playlist()
       let a = track("a"), b = track("b"), c = track("c"), d = track("d")
       pl.replace(with: [a, b, c, d])
       pl.setCurrent(2)                       // playing c
       pl.removeTracks(at: IndexSet([0, 1]))  // drop a, b
       XCTAssertEqual(pl.tracks.map { ObjectIdentifier($0) }, [c, d].map { ObjectIdentifier($0) })
       XCTAssertEqual(pl.currentIndex, 0)     // c is now row 0
   }

   func testRemoveTracksHandlesDuplicateURLsByInstance() {
       let pl = Playlist()
       let url = URL(fileURLWithPath: "/m/dup.mp3")
       let first = Track(url: url), second = Track(url: url)
       pl.replace(with: [first, second])
       pl.setCurrent(1)                       // playing the SECOND instance
       pl.removeTracks(at: IndexSet([0]))     // remove the first
       XCTAssertTrue(pl.currentTrack === second)
       XCTAssertEqual(pl.currentIndex, 0)
   }

   func testRemoveCurrentTrackAdvancesToSurvivingSlot() {
       let pl = Playlist()
       let a = track("a"), b = track("b"), c = track("c")
       pl.replace(with: [a, b, c])
       pl.setCurrent(1)                       // playing b
       pl.removeTracks(at: IndexSet([1]))     // remove the current
       XCTAssertEqual(pl.currentIndex, 1)     // c took slot 1
       XCTAssertTrue(pl.currentTrack === c)
   }

   func testSortByTitleKeepsCurrent() {
       let pl = Playlist()
       let a = track("apple"), z = track("zebra"), m = track("mango")
       pl.replace(with: [z, a, m])
       pl.setCurrent(0)                       // playing zebra
       pl.sort(by: .title)
       XCTAssertEqual(pl.tracks.map { $0.displayTitle }, ["apple", "mango", "zebra"])
       XCTAssertTrue(pl.currentTrack?.displayTitle == "zebra")
       XCTAssertEqual(pl.currentIndex, 2)
   }

   func testReverseKeepsCurrent() {
       let pl = Playlist()
       let a = track("a"), b = track("b"), c = track("c")
       pl.replace(with: [a, b, c]); pl.setCurrent(0)
       pl.reverse()
       XCTAssertEqual(pl.tracks.map { $0.displayTitle }, ["c", "b", "a"])
       XCTAssertEqual(pl.currentIndex, 2)     // a moved to the end
   }

   func testRandomizeKeepsSameSetAndCurrent() {
       let pl = Playlist()
       let ts = (0..<20).map { track("t\($0)") }
       pl.replace(with: ts); pl.setCurrent(7)
       let current = pl.currentTrack
       pl.randomizeOrder()
       XCTAssertEqual(Set(pl.tracks.map { ObjectIdentifier($0) }),
                      Set(ts.map { ObjectIdentifier($0) }))
       XCTAssertTrue(pl.currentTrack === current)
       XCTAssertEqual(pl.tracks[pl.currentIndex!] === current, true)
   }

   func testRemoveMissingDropsOnlyNonexistentLocalFiles() throws {
       let dir = FileManager.default.temporaryDirectory
           .appendingPathComponent("glowbobbin-miss-\(UUID().uuidString)")
       try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
       defer { try? FileManager.default.removeItem(at: dir) }
       let real = dir.appendingPathComponent("real.mp3")
       try Data([0]).write(to: real)
       let existing = Track(url: real)
       let gone = Track(url: dir.appendingPathComponent("gone.mp3"))
       let remote = Track(url: URL(string: "http://example.com/s.mp3")!)
       let pl = Playlist()
       pl.replace(with: [existing, gone, remote])
       pl.removeMissingFiles()
       XCTAssertEqual(pl.tracks.map { ObjectIdentifier($0) },
                      [existing, remote].map { ObjectIdentifier($0) })  // remote kept
   }
}

final class PlaylistWriterTests: XCTestCase {
    func testM3UStringShape() {
        let t = Track(url: URL(fileURLWithPath: "/m/song.mp3"), title: "Artist - Song",
                      duration: 214)
        let out = PlaylistWriter.m3uString(for: [t])
        XCTAssertTrue(out.hasPrefix("#EXTM3U\n"))
        XCTAssertTrue(out.contains("#EXTINF:214,Artist - Song\n"))
        XCTAssertTrue(out.contains("/m/song.mp3"))
    }

    func testUnknownDurationWritesMinusOne() {
        let t = Track(url: URL(fileURLWithPath: "/m/x.mp3"), title: "X")
        XCTAssertTrue(PlaylistWriter.m3uString(for: [t]).contains("#EXTINF:-1,X"))
    }

    func testEmptyWritesHeaderOnly() {
        XCTAssertEqual(PlaylistWriter.m3uString(for: []), "#EXTM3U\n")
    }

    func testRemoteURLWrittenAsAbsoluteString() {
        let t = Track(url: URL(string: "http://example.com/s.mp3")!, title: "S")
        XCTAssertTrue(PlaylistWriter.m3uString(for: [t]).contains("http://example.com/s.mp3"))
    }

    func testWriteRoundTripsThroughImporter() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("glowbobbin-write-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let local = dir.appendingPathComponent("a.mp3")
        try Data([0]).write(to: local)
        let tracks = [Track(url: local, title: "A"),
                      Track(url: URL(string: "https://example.com/b.mp3")!, title: "B")]
        let out = dir.appendingPathComponent("list.m3u8")
        try PlaylistWriter.write(tracks, to: out)
        let parsed = PlaylistImporter.tracks(from: out)
        XCTAssertEqual(parsed.map { $0.url!.absoluteString },
                       tracks.map { $0.url!.absoluteString })
    }
}

final class PlaylistBottomBarLayoutTests: XCTestCase {
    private func bottom(_ width: CGFloat) -> CGRect {
        CGRect(x: 0, y: 200, width: width, height: 38)
    }
    private let leftCluster: [PlaylistButton] = [.add, .rem, .sel, .misc]
    private let transport: [PlaylistButton] = [.prev, .play, .pause, .stop, .next, .eject]

    func testLeftClusterOrderedLeftToRightAndAnchored() {
        for classic in [false, true] {
            let b = bottom(275)
            let xs = leftCluster.map { PlaylistBottomBarLayout.rect(for: $0, bottomRect: b, classic: classic)!.minX }
            XCTAssertEqual(xs, xs.sorted())                       // ascending
            XCTAssertGreaterThanOrEqual(xs.first!, b.minX)        // inside left edge
            // Left cluster stays put when the window widens (left-anchored).
            let wide = bottom(400)
            XCTAssertEqual(PlaylistBottomBarLayout.rect(for: .add, bottomRect: wide, classic: classic)!.minX,
                          PlaylistBottomBarLayout.rect(for: .add, bottomRect: b, classic: classic)!.minX)
        }
    }

    func testListRightAnchored() {
        for classic in [false, true] {
            let list275 = PlaylistBottomBarLayout.rect(for: .list, bottomRect: bottom(275), classic: classic)!
            let list400 = PlaylistBottomBarLayout.rect(for: .list, bottomRect: bottom(400), classic: classic)!
            XCTAssertEqual(275 - list275.maxX, 400 - list400.maxX)  // constant right inset
        }
    }

    func testNoOverlapAndWithinBottomAtMinWidth() {
        for classic in [false, true] {
            let b = bottom(275)
            let all = leftCluster + transport + [.list]
            let rects = all.map { PlaylistBottomBarLayout.rect(for: $0, bottomRect: b, classic: classic)! }
            for r in rects { XCTAssertTrue(b.contains(r)) }
            for i in 0..<rects.count {
                for j in (i + 1)..<rects.count {
                    XCTAssertFalse(rects[i].intersects(rects[j]), "\(all[i]) overlaps \(all[j]) (classic: \(classic))")
                }
            }
        }
    }

    func testTransportOrderedAndLeftOfList() {
        for classic in [false, true] {
            let b = bottom(400)
            let xs = transport.map { PlaylistBottomBarLayout.rect(for: $0, bottomRect: b, classic: classic)!.minX }
            XCTAssertEqual(xs, xs.sorted())
            let listMinX = PlaylistBottomBarLayout.rect(for: .list, bottomRect: b, classic: classic)!.minX
            XCTAssertLessThan(xs.max()!, listMinX)
        }
    }
}

final class EQSliderCropTests: XCTestCase {
    func testSliderWellWidthIs14() {
        // The eqmain.bmp band-slider frames are 14px wells at a 15px pitch;
        // cropping 15 pulls in the 1px inter-frame boundary column (bright cyan
        // on some skins). Canonical well width is 14.
        let c0 = WinampSprites.eqSliderBackground(frame: 0)
        XCTAssertEqual(c0.rect.width, 14)
        XCTAssertEqual(c0.rect.height, 63)
        XCTAssertEqual(c0.rect.origin.x, 13)   // first frame x-offset unchanged
        XCTAssertEqual(c0.rect.origin.y, 164)
        // Pitch stays 15: frame 1 starts 15px right of frame 0.
        let c1 = WinampSprites.eqSliderBackground(frame: 1)
        XCTAssertEqual(c1.rect.origin.x, 28)
        // The draw rect must match the crop width so the image isn't stretched.
        XCTAssertEqual(Layout.eqBandBackgroundSize.width, 14)
    }
}

final class EQGraphColorsTests: XCTestCase {
    func testEndpointsAndMidpoint() {
        XCTAssertEqual(EQGraphColors.index(forNormalized: 0.0), 0)    // -12 dB
        XCTAssertEqual(EQGraphColors.index(forNormalized: 0.5), 9)    //   0 dB
        XCTAssertEqual(EQGraphColors.index(forNormalized: 1.0), 18)   // +12 dB
    }

    func testClampsOutOfRange() {
        XCTAssertEqual(EQGraphColors.index(forNormalized: -0.3), 0)
        XCTAssertEqual(EQGraphColors.index(forNormalized: 1.7), 18)
    }

    func testMonotonicNonDecreasing() {
        var last = -1
        for step in 0...20 {
            let i = EQGraphColors.index(forNormalized: CGFloat(step) / 20.0)
            XCTAssertGreaterThanOrEqual(i, last)
            last = i
        }
    }
}

final class EQLineColorReaderTests: XCTestCase {
    // Build a top-down RGBA8 buffer and place known colors down the vertical
    // EQ-line strip at x=115, y=294…312 (index -> y offset).
    private func buffer(width: Int, height: Int, stripColors: [(UInt8, UInt8, UInt8)]) -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        for (i, c) in stripColors.enumerated() {
            let o = ((294 + i) * width + 115) * 4
            buf[o] = c.0; buf[o+1] = c.1; buf[o+2] = c.2; buf[o+3] = 255
        }
        return buf
    }

    func testReadsStripBottomToTop() {
        let w = 275, h = 315
        // Fill the strip by y offset: y=294 (top) = red, y=312 (bottom) = green,
        // middle = mid-gray. Reader returns bottom->top, so out[0] must be the
        // BOTTOM pixel (green) and out[18] the TOP pixel (red).
        var strip: [(UInt8, UInt8, UInt8)] = []
        for i in 0..<19 {
            if i == 0 { strip.append((255, 0, 0)) }          // y=294 top
            else if i == 18 { strip.append((0, 255, 0)) }    // y=312 bottom
            else { strip.append((128, 128, 128)) }
        }
        let buf = buffer(width: w, height: h, stripColors: strip)
        let out = EQLineColorReader.colors(rgba8: buf, width: w, height: h)
        XCTAssertNotNil(out)
        XCTAssertEqual(out?.count, 19)
        let bottom = out![0].usingColorSpace(.sRGB)!   // curve bottom (−12 dB) = y=312 green
        let top = out![18].usingColorSpace(.sRGB)!     // curve top (+12 dB) = y=294 red
        XCTAssertEqual(bottom.greenComponent, 1, accuracy: 0.02)
        XCTAssertEqual(bottom.redComponent, 0, accuracy: 0.02)
        XCTAssertEqual(top.redComponent, 1, accuracy: 0.02)
        XCTAssertEqual(top.greenComponent, 0, accuracy: 0.02)
    }

    func testTooSmallBufferReturnsNil() {
        let w = 100, h = 100   // can't contain x=115 or rows 294…312
        let buf = [UInt8](repeating: 0, count: w * h * 4)
        XCTAssertNil(EQLineColorReader.colors(rgba8: buf, width: w, height: h))
    }

    func testDefaultEQLineColorsHas19StopsBottomToTop() {
        // EQView.drawGraph draws nothing unless the palette has exactly 19
        // colors; the default skin + fallback must satisfy that invariant, and
        // run cold (green, bottom) -> hot (red, top).
        let colors = DefaultSkin.defaultEQLineColors()
        XCTAssertEqual(colors.count, EQGraphColors.count)   // 19
        let bottom = colors.first!.usingColorSpace(.sRGB)!
        let top = colors.last!.usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(bottom.greenComponent, bottom.redComponent)   // green-ish bottom
        XCTAssertGreaterThan(top.redComponent, top.greenComponent)         // red-ish top
    }
}

final class RegionParserTests: XCTestCase {
    func testClassifiedMultiPolygonNormal() {
        let text = """
        [Normal]
        NumPoints=4,4,4,4,4,4,4
        PointList=5,0 270,0 270,115 5,115 3,1 272,1 272,114 3,114 2,2 273,2 273,113 2,113 1,3 274,3 274,112 1,112 0,5 275,5 275,110 0,110 4,114 271,114 271,115 4,115 6,115 269,115 269,116 6,116
        """
        let polys = RegionParser.parse(text)[.normal]
        XCTAssertEqual(polys?.count, 7)
        XCTAssertEqual(polys?.first?.count, 4)
        XCTAssertEqual(polys?.first?.first, CGPoint(x: 5, y: 0))
        XCTAssertEqual(polys?.last?.last, CGPoint(x: 6, y: 116))
    }

    func testMountainDewCommaTrailingCommaAndShade() {
        let text = """
        [Normal]
        NumPoints=16
        PointList=6,0,269,0,272,1,274,3,275,6,275,110,274,113,272,115,269,116,6,116,3,115,1,113,0,110,0,6,1,3,3,1,
        [WindowShade]
        NumPoints=10
        PointList=0,7,1,5,4,2,6,1,269,1,271,2,274,5,275,8,275,14,0,14,
        """
        let map = RegionParser.parse(text)
        XCTAssertEqual(map[.normal]?.count, 1)
        XCTAssertEqual(map[.normal]?.first?.count, 16)   // trailing comma adds no bogus point
        XCTAssertEqual(map[.normal]?.first?.first, CGPoint(x: 6, y: 0))
        XCTAssertEqual(map[.normal]?.first?.last, CGPoint(x: 3, y: 1))
        XCTAssertEqual(map[.windowShade]?.first?.count, 10)
    }

    func testGrammarRobustnessCommentsSpacesAndCase() {
        let text = """
        ; a leading comment with digits 9,9,9,9
        [nOrMaL]
        NumPoints = 4    ; four points
        Pointlist= 0,0, 10,0, 10,10, 0,10   ; a square
        """
        let polys = RegionParser.parse(text)[.normal]
        XCTAssertEqual(polys?.count, 1)
        XCTAssertEqual(polys?.first?.count, 4)
        XCTAssertEqual(polys?.first, [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0),
                                      CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)])
    }

    func testStrictValidationRejectsBadPolygons() {
        // NumPoints declares 4 but only 3 pairs present -> reject, not a triangle.
        let incomplete = "[Normal]\nNumPoints=4\nPointList=0,0 10,0 10,10"
        XCTAssertNil(RegionParser.parse(incomplete)[.normal])
        // Collinear / zero-area -> rejected.
        let degenerate = "[Normal]\nNumPoints=3\nPointList=0,0 1,1 2,2"
        XCTAssertNil(RegionParser.parse(degenerate)[.normal])
        // Non-positive NumPoints -> rejected.
        let nonpositive = "[Normal]\nNumPoints=0\nPointList=0,0 10,0 10,10 0,10"
        XCTAssertNil(RegionParser.parse(nonpositive)[.normal])
        // Missing section stays absent; empty input -> empty map.
        XCTAssertNil(RegionParser.parse("[Normal]\nNumPoints=4\nPointList=")[.normal])
        XCTAssertTrue(RegionParser.parse("").isEmpty)
    }

    func testSecondPolygonSurvivesWhenLaterOneIsIncomplete() {
        // First polygon complete (4), second declared 4 but only 2 pairs -> keep first, drop second.
        let text = "[Normal]\nNumPoints=4,4\nPointList=0,0 10,0 10,10 0,10 5,5 6,6"
        let polys = RegionParser.parse(text)[.normal]
        XCTAssertEqual(polys?.count, 1)
        XCTAssertEqual(polys?.first?.count, 4)
    }

    func testMalformedDoesNotTrapOrLeak() {
        // A huge NumPoints after a valid polygon must not overflow/trap.
        let overflow = "[Normal]\nNumPoints=3,9223372036854775807\nPointList=0,0 10,0 10,10 5,5 6,6"
        let polys = RegionParser.parse(overflow)[.normal]
        XCTAssertEqual(polys?.count, 1)   // triangle kept; giant polygon rejected without crashing
        // Points under an UNKNOWN section must not leak into a later empty section.
        let leak = """
        [Playlist]
        NumPoints=4
        PointList=0,0 10,0 10,10 0,10
        [Normal]
        """
        XCTAssertNil(RegionParser.parse(leak)[.normal])
    }

    func testWindowsAndMacLineEndingsParse() {
        // Real WSZ skins ship CRLF; Swift treats "\r\n" as one Character, so a
        // naive character-split silently drops everything. Lock CRLF + lone-CR.
        let crlf = "[Normal]\r\nNumPoints=4\r\nPointList=0,0 10,0 10,10 0,10\r\n"
        let crlfPolys = RegionParser.parse(crlf)[.normal]
        XCTAssertEqual(crlfPolys?.count, 1)
        XCTAssertEqual(crlfPolys?.first?.count, 4)
        XCTAssertEqual(crlfPolys?.first?.first, CGPoint(x: 0, y: 0))
        XCTAssertEqual(crlfPolys?.first?.last, CGPoint(x: 0, y: 10))

        let cr = "[Normal]\rNumPoints=4\rPointList=0,0 10,0 10,10 0,10\r"
        let crPolys = RegionParser.parse(cr)[.normal]
        XCTAssertEqual(crPolys?.count, 1)
        XCTAssertEqual(crPolys?.first?.count, 4)
    }
}

final class RegionPathTests: XCTestCase {
    // Two overlapping squares with OPPOSITE winding. Non-zero fill without
    // winding normalization would cancel the overlap into a hole; normalization
    // must make the union solid.
    func testOppositeWindingSquaresUnionHasNoHole() {
        let cw: [CGPoint] = [.init(x: 0, y: 0), .init(x: 0, y: 10),
                             .init(x: 10, y: 10), .init(x: 10, y: 0)]        // one orientation
        let ccw: [CGPoint] = [.init(x: 5, y: 5), .init(x: 15, y: 5),
                              .init(x: 15, y: 15), .init(x: 5, y: 15)]       // opposite orientation
        let path = RegionPath.path(from: [cw, ccw])
        // A point inside the overlap must be inside the union.
        XCTAssertTrue(path.contains(CGPoint(x: 7, y: 7), using: .winding))
        // Points unique to each square are inside.
        XCTAssertTrue(path.contains(CGPoint(x: 2, y: 2), using: .winding))
        XCTAssertTrue(path.contains(CGPoint(x: 13, y: 13), using: .winding))
        // A point outside both is outside.
        XCTAssertFalse(path.contains(CGPoint(x: 20, y: 20), using: .winding))
    }

    // A concave polygon (a square with a notch cut into the top edge) must keep
    // its lobe filled and its notch empty after winding normalization.
    func testConcavePolygonKeepsNotch() {
        let concave: [CGPoint] = [
            .init(x: 0, y: 0), .init(x: 20, y: 0), .init(x: 20, y: 20),
            .init(x: 12, y: 20), .init(x: 12, y: 8), .init(x: 8, y: 8),
            .init(x: 8, y: 20), .init(x: 0, y: 20)
        ]
        let path = RegionPath.path(from: [concave])
        XCTAssertTrue(path.contains(CGPoint(x: 4, y: 15), using: .winding))   // left lobe
        XCTAssertTrue(path.contains(CGPoint(x: 16, y: 15), using: .winding))  // right lobe
        XCTAssertFalse(path.contains(CGPoint(x: 10, y: 15), using: .winding)) // in the notch
    }
}

final class SkinRegionTests: XCTestCase {
    func testDefaultSkinIsRectangular() {
        let skin = DefaultSkin()
        for s in [RegionSection.normal, .windowShade, .equalizer, .equalizerWS] {
            XCTAssertNil(skin.regionPolygons(s))
        }
    }

    func testWSZSkinParsesRegionFromArchive() throws {
        let region = "[Normal]\nNumPoints=4\nPointList=0,0 275,0 275,116 0,116\n"
        let data = try RegionFixture.makeWSZ(main: "x", region: region)
        let skin = try XCTUnwrap(WSZSkin(wszData: data, name: "fixture"))
        let polys = skin.regionPolygons(.normal)
        XCTAssertEqual(polys?.count, 1)
        XCTAssertEqual(polys?.first?.count, 4)
        XCTAssertNil(skin.regionPolygons(.equalizer))
    }
}

/// Builds a minimal `.wsz` (zip) with a fake main.bmp and a region.txt.
enum RegionFixture {
    static func makeWSZ(main: String, region: String) throws -> Data {
        try makeWSZ(files: ["main.bmp": Data(main.utf8),
                            "region.txt": Data(region.utf8)])
    }

    /// Build a minimal `.wsz` from arbitrary named entries (bytes preserved
    /// exactly, so callers can encode CRLF line endings).
    static func makeWSZ(files: [String: Data]) throws -> Data {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var paths: [String] = []
        for (name, bytes) in files {
            let u = dir.appendingPathComponent(name)
            try bytes.write(to: u)
            paths.append(u.path)
        }
        let zipURL = dir.appendingPathComponent("skin.wsz")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-q", "-r", "-j", "-0", zipURL.path] + paths
        try p.run(); p.waitUntilExit()
        return try Data(contentsOf: zipURL)
    }
}

final class WSZSkinCRLFParsingTests: XCTestCase {
    // Real Windows skins ship viscolor.txt / pledit.txt with CRLF line endings.
    // Swift treats "\r\n" as one grapheme, so a Character-based split silently
    // reads the whole file as one line and every color falls back to default.
    func testViscolorParsesWithCRLF() throws {
        var vis = ""
        for i in 0..<24 { vis += "\(i * 10),\(i),\(i * 2), // color \(i)\r\n" }
        let data = try RegionFixture.makeWSZ(files: ["main.bmp": Data("x".utf8),
                                                     "viscolor.txt": Data(vis.utf8)])
        let skin = try XCTUnwrap(WSZSkin(wszData: data, name: "crlf"))
        let c2 = skin.visualizerColors[2].usingColorSpace(.sRGB)!   // "20,2,4"
        XCTAssertEqual(c2.redComponent, 20.0 / 255, accuracy: 0.01)
        XCTAssertEqual(c2.greenComponent, 2.0 / 255, accuracy: 0.01)
        // Must NOT be the default palette (idx2 ~= 255,72,0).
        XCTAssertLessThan(c2.redComponent, 0.5)
    }

    func testPleditColorsParseWithCRLF() throws {
        let pledit = "[Text]\r\nNormal=#FF8800\r\nCurrent=#00FF00\r\nNormalBG=#101010\r\n"
        let data = try RegionFixture.makeWSZ(files: ["main.bmp": Data("x".utf8),
                                                     "pledit.txt": Data(pledit.utf8)])
        let skin = try XCTUnwrap(WSZSkin(wszData: data, name: "crlf"))
        let normal = skin.playlistColors.normalText.usingColorSpace(.sRGB)!
        XCTAssertEqual(normal.redComponent, 1.0, accuracy: 0.02)      // FF
        XCTAssertEqual(normal.greenComponent, 0x88 / 255.0, accuracy: 0.02)
    }
}

final class SkinDragViewHitTestTests: XCTestCase {
    func testHitTestRejectsPointsOutsideRegion() {
        let view = SkinDragView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = view

        // Triangle in the TOP-LEFT region (view/flipped coords, y-down):
        // (0,0)-(200,0)-(0,80). Interior satisfies 2x + 5y < 400, x>0, y>0.
        let path = RegionPath.path(from: [[.init(x: 0, y: 0),
                                           .init(x: 200, y: 0),
                                           .init(x: 0, y: 80)]])

        // With NO region set, an interior-ish point hits the view.
        let inLocal = NSPoint(x: 20, y: 20)     // 40 + 100 = 140 < 400 -> inside triangle
        let outLocal = NSPoint(x: 20, y: 180)   // 40 + 900 = 940 -> outside triangle
        let inSuper = view.convert(inLocal, to: view.superview)
        let outSuper = view.convert(outLocal, to: view.superview)

        XCTAssertNotNil(view.hitTest(inSuper))   // no path yet
        view.regionClipPath = path
        XCTAssertNotNil(view.hitTest(inSuper))   // inside shape -> hit
        XCTAssertNil(view.hitTest(outSuper))     // outside shape -> pass through
    }
}

final class AnalyzerColorsTests: XCTestCase {
    // Winamp convention: viscolor.txt index 2 = TOP of the analyzer bar,
    // index 17 = BOTTOM. Row 0 is the bottom row.
    func testBottomRowMapsToIndex17TopRowToIndex2() {
        XCTAssertEqual(AnalyzerColors.index(forRow: 0, rowCount: 16), 17)
        XCTAssertEqual(AnalyzerColors.index(forRow: 15, rowCount: 16), 2)
    }

    func testIndicesStayInPaletteRangeAndDecreaseUpward() {
        var prev = 18
        for row in 0..<16 {
            let idx = AnalyzerColors.index(forRow: row, rowCount: 16)
            XCTAssertGreaterThanOrEqual(idx, 2)
            XCTAssertLessThanOrEqual(idx, 17)
            XCTAssertLessThan(idx, prev)   // strictly decreasing bottom -> top
            prev = idx
        }
    }

    func testDefaultPaletteHasHotTopGreenBottom() {
        // Index 2 (top) must be hot (red-dominant) and index 17 (bottom) green,
        // matching the Winamp orientation after the drawVisualizer fix.
        let colors = DefaultSkin.defaultVisualizerColors()
        XCTAssertEqual(colors.count, 24)
        let top = colors[2].usingColorSpace(.sRGB)!
        let bottom = colors[17].usingColorSpace(.sRGB)!
        XCTAssertGreaterThan(top.redComponent, top.greenComponent)      // hot top
        XCTAssertGreaterThan(bottom.greenComponent, bottom.redComponent) // green bottom
    }
}

enum CursorFixtures {
    static func chunk(_ id: String, _ body: [UInt8]) -> [UInt8] {
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
                                         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        var out = Array(id.utf8) + u32(body.count) + body
        if body.count & 1 == 1 { out.append(0) }        // word-align
        return out
    }

    /// Build a RIFF/ACON. `frames` are raw ICO payloads. `seq`/`rate` optional.
    /// `cSteps` overrides the step count (else seq length, else frame count).
    static func makeANI(frames: [[UInt8]], seq: [Int]?, rate: [Int]?,
                        iDispRate: Int, cSteps: Int? = nil) -> [UInt8] {
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
                                         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        let steps = cSteps ?? (seq?.count ?? frames.count)
        var anih: [UInt8] = []
        anih += u32(36) + u32(frames.count) + u32(steps)   // cbSize, cFrames, cSteps
        anih += u32(0) + u32(0) + u32(0) + u32(0)          // w,h,bitCount,planes
        anih += u32(iDispRate) + u32(1)                    // iDispRate(+28), flags(+32, bit0=icons)
        var body = chunk("anih", anih)
        if let rate { body += chunk("rate", rate.flatMap(u32)) }
        if let seq { body += chunk("seq ", seq.flatMap(u32)) }
        var fram: [UInt8] = Array("fram".utf8)
        for f in frames { fram += chunk("icon", f) }
        body += chunk("LIST", fram)
        return Array("RIFF".utf8) + u32(4 + body.count) + Array("ACON".utf8) + body
    }

    static func solidICO(_ index: UInt8) -> [UInt8] {
        makeICO(width: 2, height: 2, hotspot: (0, 0),
                palette: [(0, 0, 0), (index, index, index)],
                indices: [1, 1, 1, 1], transparent: [Bool](repeating: false, count: 4))
    }

    // Build a single-image CUR/ICO payload (ICONDIR + 1 entry + 8bpp DIB).
    // `indices` and `transparent` are top-down, row-major, width*height.
    static func makeICO(width w: Int, height h: Int, hotspot: (Int, Int),
                        palette: [(UInt8, UInt8, UInt8)],
                        indices: [UInt8], transparent: [Bool]) -> [UInt8] {
        func u16(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff)] }
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
                                         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        let palCount = 256
        let xorStride = ((w * 8 + 31) / 32) * 4
        let andStride = ((w + 31) / 32) * 4
        var dib: [UInt8] = []
        dib += u32(40)                    // biSize
        dib += u32(w)                     // biWidth
        dib += u32(h * 2)                 // biHeight (XOR + AND)
        dib += u16(1)                     // biPlanes
        dib += u16(8)                     // biBitCount
        dib += u32(0)                     // biCompression
        dib += u32(0) + u32(0) + u32(0) + u32(palCount) + u32(0)  // sizeImage,xppm,yppm,clrUsed,clrImp
        for i in 0..<palCount {
            let (r, g, b) = i < palette.count ? palette[i] : (0, 0, 0)
            dib += [b, g, r, 0]           // RGBQUAD B,G,R,reserved
        }
        // XOR bitmap, bottom-up
        for row in 0..<h {
            let src = h - 1 - row
            var line = [UInt8](repeating: 0, count: xorStride)
            for x in 0..<w { line[x] = indices[src * w + x] }
            dib += line
        }
        // AND mask, bottom-up, MSB-first (1 = transparent)
        for row in 0..<h {
            let src = h - 1 - row
            var line = [UInt8](repeating: 0, count: andStride)
            for x in 0..<w where transparent[src * w + x] { line[x >> 3] |= UInt8(0x80 >> (x & 7)) }
            dib += line
        }
        var out: [UInt8] = []
        out += u16(0) + u16(2) + u16(1)   // ICONDIR reserved, type=2 (cursor), count=1
        out += [UInt8(w), UInt8(h), 0, 0] // entry w,h,colorCount,reserved
        out += u16(hotspot.0) + u16(hotspot.1)
        out += u32(dib.count)             // bytesInRes
        out += u32(22)                    // imageOffset (6 + 16)
        out += dib
        return out
    }
}

final class CURDecoderTests: XCTestCase {
    func testDecodesColorsTransparencyAndHotspot() {
        let w = 4, h = 4
        let palette: [(UInt8, UInt8, UInt8)] = [(0, 0, 0), (10, 20, 30), (200, 100, 50)]
        // Top row index 1 (colorA), bottom row index 2 (colorB), middle index 2.
        // Distinct top/bottom opaque colors prove the XOR rows are flipped the
        // right way up (not just the mask).
        var idx = [UInt8](repeating: 2, count: w * h)
        for x in 0..<w { idx[x] = 1 }                 // top row = index 1
        var tr = [Bool](repeating: false, count: w * h)
        tr[3 * w + 3] = true                          // one transparent pixel (bottom-right)
        let data = CursorFixtures.makeICO(width: w, height: h, hotspot: (1, 2),
                                          palette: palette, indices: idx, transparent: tr)
        let img = CURDecoder.decode(data)
        XCTAssertNotNil(img)
        XCTAssertEqual(img?.width, 4); XCTAssertEqual(img?.height, 4)
        XCTAssertEqual(img?.hotspot, CGPoint(x: 1, y: 2))
        // top-left (0,0): index 1 -> (10,20,30) opaque
        XCTAssertEqual(img!.rgba[0], 10); XCTAssertEqual(img!.rgba[1], 20)
        XCTAssertEqual(img!.rgba[2], 30); XCTAssertEqual(img!.rgba[3], 255)
        // bottom-left (0,3): index 2 -> (200,100,50) opaque (distinct from top row)
        let bo = ((h - 1) * w + 0) * 4
        XCTAssertEqual(img!.rgba[bo], 200); XCTAssertEqual(img!.rgba[bo + 3], 255)
        // bottom-right (3,3): transparent
        let to = ((h - 1) * w + 3) * 4
        XCTAssertEqual(img!.rgba[to + 3], 0)
    }

    func testRejectsMalformed() {
        XCTAssertNil(CURDecoder.decode([0, 1, 2]))                 // too short
        // 24bpp is unsupported -> nil (flip bitcount in a valid-ish buffer)
        var d = CursorFixtures.makeICO(width: 2, height: 2, hotspot: (0, 0),
                                       palette: [(1, 1, 1)], indices: [0, 0, 0, 0],
                                       transparent: [Bool](repeating: false, count: 4))
        d[22 + 14] = 24   // biBitCount at imageOffset(22)+14
        XCTAssertNil(CURDecoder.decode(d))
    }
}

final class ANIDecoderTests: XCTestCase {
    func testStepsFollowSeqOrder() {
        let f = [CursorFixtures.solidICO(10), CursorFixtures.solidICO(20)]
        let data = CursorFixtures.makeANI(frames: f, seq: [1, 0], rate: nil, iDispRate: 6)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 2)
        XCTAssertEqual(steps?[0].image.rgba[0], 20)    // seq[0] = frame 1
        XCTAssertEqual(steps?[1].image.rgba[0], 10)    // seq[1] = frame 0
        XCTAssertEqual(steps?[0].duration ?? 0, 6.0 / 60.0, accuracy: 0.001)
    }

    func testNoSeqUsesFrameOrderAndRate() {
        let f = [CursorFixtures.solidICO(10), CursorFixtures.solidICO(20)]
        let data = CursorFixtures.makeANI(frames: f, seq: nil, rate: [3, 9], iDispRate: 6)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 2)
        XCTAssertEqual(steps?[0].image.rgba[0], 10)
        XCTAssertEqual(steps?[0].duration ?? 0, 3.0 / 60.0, accuracy: 0.001)
        XCTAssertEqual(steps?[1].duration ?? 0, 9.0 / 60.0, accuracy: 0.001)
    }

    func testOutOfRangeSeqIndexSkippedOthersMapCorrectly() {
        // Slot 1 is malformed (decodes to nil). seq skips slot 1 and references
        // slot 2 directly: a nil-preserving decoder keeps frames in ORIGINAL
        // slots, so seq [0,2] -> [frame0, frame2]. A compacting decoder would
        // drop the nil, making index 2 out of range (only 2 frames) -> just [10].
        let f = [CursorFixtures.solidICO(10), [UInt8]([0, 0, 1, 2]), CursorFixtures.solidICO(20)]
        let data = CursorFixtures.makeANI(frames: f, seq: [0, 2], rate: nil, iDispRate: 6)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 2)                // proves frame stayed in slot 2
        XCTAssertEqual(steps?[0].image.rgba[0], 10)
        XCTAssertEqual(steps?[1].image.rgba[0], 20)
    }

    func testShortSeqFallsBackToFrameIndex() {
        // cSteps=2 but seq only lists one entry -> step 1 falls back to frame 1.
        let f = [CursorFixtures.solidICO(10), CursorFixtures.solidICO(20)]
        let data = CursorFixtures.makeANI(frames: f, seq: [0], rate: nil, iDispRate: 6, cSteps: 2)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 2)
        XCTAssertEqual(steps?[0].image.rgba[0], 10)    // seq[0]
        XCTAssertEqual(steps?[1].image.rgba[0], 20)    // fallback to frame 1
    }

    func testOddSizedChunkKeepsWalkAligned() {
        // Inject an odd-length unknown chunk before the LIST; the word-aligned
        // walk must still find both frames.
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
                                         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)] }
        var data = CursorFixtures.makeANI(frames: [CursorFixtures.solidICO(10),
                                                   CursorFixtures.solidICO(20)],
                                          seq: nil, rate: nil, iDispRate: 6)
        // Splice an odd (3-byte) "junk" chunk right after "ACON" (offset 12).
        let junk = CursorFixtures.chunk("junk", [1, 2, 3])   // 3-byte body -> padded to 4
        data.insert(contentsOf: junk, at: 12)
        // Fix the RIFF size field so riffEnd covers the inserted bytes.
        let newSize = data.count - 8
        for (i, b) in u32(newSize).enumerated() { data[4 + i] = b }
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 2)
    }

    func testZeroRateClampedToOneJiffy() {
        let f = [CursorFixtures.solidICO(10)]
        let data = CursorFixtures.makeANI(frames: f, seq: nil, rate: [0], iDispRate: 0)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?[0].duration ?? 0, 1.0 / 60.0, accuracy: 0.001)
    }

    func testBareCurIsSingleStep() {
        let steps = ANIDecoder.decode(CursorFixtures.solidICO(42))
        XCTAssertEqual(steps?.count, 1)
        XCTAssertEqual(steps?[0].image.rgba[0], 42)
    }

    func testMalformedReturnsNil() {
        XCTAssertNil(ANIDecoder.decode(Array("NOPE".utf8)))
        XCTAssertNil(ANIDecoder.decode([]))
    }

    func testHugeCStepsDoesNotHang() {
        // A crafted cSteps of 0x7FFFFFFF must NOT loop billions of times; it
        // clamps to the frame/seq bound and returns quickly.
        let f = [CursorFixtures.solidICO(10)]
        let data = CursorFixtures.makeANI(frames: f, seq: nil, rate: nil,
                                          iDispRate: 6, cSteps: 0x7FFF_FFFF)
        let steps = ANIDecoder.decode(data)
        XCTAssertEqual(steps?.count, 1)   // clamped to 1 frame, no hang
        XCTAssertEqual(steps?[0].image.rgba[0], 10)
    }
 }

final class AnimatedCursorTests: XCTestCase {
    private func step(_ v: UInt8, _ dur: TimeInterval) -> CursorStep {
       let img = CURDecoder.decode(CursorFixtures.solidICO(v))!
       return CursorStep(image: img, duration: dur)
    }

    func testPicksStepByElapsedAndWraps() {
       let a = AnimatedCursor(steps: [step(10, 0.1), step(20, 0.2)])!
       XCTAssertTrue(a.isAnimated)
       XCTAssertEqual(a.totalDuration, 0.3, accuracy: 0.0001)
       // 0.05 -> step0; 0.15 -> step1; 0.35 -> wraps to 0.05 -> step0
       XCTAssertEqual(a.cursor(atElapsed: 0.05), a.cursor(atElapsed: 0.35))
       XCTAssertNotEqual(a.cursor(atElapsed: 0.05), a.cursor(atElapsed: 0.15))
    }

    func testEmptyStepsIsNil() {
       XCTAssertNil(AnimatedCursor(steps: []))
    }

    func testSingleStepNotAnimated() {
       let a = AnimatedCursor(steps: [step(5, 0.1)])!
       XCTAssertFalse(a.isAnimated)
    }
}

final class CursorNameTests: XCTestCase {
    func testFileNameAndCount() {
       XCTAssertEqual(CursorName.volbal.fileName, "volbal.cur")
       XCTAssertEqual(CursorName.mmenu.fileName, "mmenu.cur")
       XCTAssertEqual(CursorName.allCases.count, 24)
       // Dead aliases must NOT be present.
       XCTAssertFalse(CursorName.allCases.contains { ["volbar", "wsclose", "wswinbut", "wsmin"].contains($0.rawValue) })
    }
}

final class SkinCursorTests: XCTestCase {
    func testDefaultSkinHasNoCursors() {
        let skin = DefaultSkin()
        for n in CursorName.allCases { XCTAssertNil(skin.cursor(n)) }
    }

    func testWSZSkinDecodesAndCachesCursor() throws {
        let ani = CursorFixtures.makeANI(frames: [CursorFixtures.solidICO(10),
                                                  CursorFixtures.solidICO(20)],
                                         seq: nil, rate: nil, iDispRate: 6)
        let data = try RegionFixture.makeWSZ(files: ["main.bmp": Data("x".utf8),
                                                     "normal.cur": Data(ani)])
        let skin = try XCTUnwrap(WSZSkin(wszData: data, name: "cur"))
        let c = skin.cursor(.normal)
        XCTAssertNotNil(c)
        XCTAssertTrue(c?.isAnimated ?? false)
        XCTAssertTrue(skin.cursor(.normal) === c)   // cached (same instance)
        XCTAssertNil(skin.cursor(.eqslid))          // absent file -> nil
    }
}

final class CursorRegionTests: XCTestCase {
    private let mainSize = Layout.mainSize
    private func mainName(_ x: CGFloat, _ y: CGFloat, shaded: Bool = false) -> CursorName {
        CursorRegion.name(at: CGPoint(x: x, y: y), window: .main, size: mainSize, shaded: shaded)
    }

    func testMainRegions() {
        XCTAssertEqual(mainName(268, 6), .close)        // close button (264..273, 3..12)
        XCTAssertEqual(mainName(248, 6), .min)          // minimize (244..253)
        XCTAssertEqual(mainName(258, 6), .winbut)       // shade button (254..263)
        XCTAssertEqual(mainName(120, 6), .titlebar)     // titlebar, away from buttons
        XCTAssertEqual(mainName(140, 76), .posbar)      // posBar y72..82
        XCTAssertEqual(mainName(130, 63), .volbal)      // volumeBar x107..175 y57..70
        XCTAssertEqual(mainName(190, 63), .volbal)      // balanceBar -> also volbal
        XCTAssertEqual(mainName(180, 30), .songname)    // songTitle x111..263 y27..34
        XCTAssertEqual(mainName(50, 95), .normal)       // transport area -> base
    }

    func testPriorityCloseBeatsTitlebar() {
        // The close button lies within the titlebar band (y 3..12 ⊂ 0..14);
        // it must win.
        XCTAssertEqual(mainName(268, 6), .close)
    }

    func testMainShade() {
        XCTAssertEqual(mainName(200, 6, shaded: true), .wsposbar)   // mainShadePosBar x188..238
        XCTAssertEqual(mainName(120, 6, shaded: true), .wsnormal)
    }

    func testEQ() {
        func eq(_ x: CGFloat, _ y: CGFloat, s: Bool = false) -> CursorName {
            CursorRegion.name(at: CGPoint(x: x, y: y), window: .equalizer, size: Layout.eqSize, shaded: s)
        }
        XCTAssertEqual(eq(268, 6), .eqclose)            // eqCloseButton
        XCTAssertEqual(eq(120, 6), .eqtitle)            // eqTitlebar
        XCTAssertEqual(eq(78, 45), .eqslid)             // first band column
        XCTAssertEqual(eq(50, 100), .eqnormal)          // left of the bands (x<78)
        // Shade: whole window -> eqtitle, except close.
        XCTAssertEqual(eq(120, 6, s: true), .eqtitle)
        XCTAssertEqual(eq(150, 10, s: true), .eqtitle)
        XCTAssertEqual(eq(268, 6, s: true), .eqclose)
    }

    func testPlaylist() {
        let sz = CGSize(width: 275, height: 232)
        func pl(_ x: CGFloat, _ y: CGFloat, s: Bool = false) -> CursorName {
            CursorRegion.name(at: CGPoint(x: x, y: y), window: .playlist, size: sz, shaded: s)
        }
        XCTAssertEqual(pl(10, 5), .ptbar)               // title chrome (top 20)
        // Close button: a point inside Layout.playlistCloseButton(width: 275).
        let close = Layout.playlistCloseButton(width: 275)
        XCTAssertEqual(pl(close.midX, close.midY), .pclose)
        XCTAssertEqual(pl(269, 226), .psize)            // resize grip bottom-right 15x15
        XCTAssertEqual(pl(269, 100), .pvscroll)         // right border column in body
        XCTAssertEqual(pl(140, 100), .pnormal)          // list body
        XCTAssertEqual(pl(140, 215), .pnormal)          // bottom bar -> base (no dedicated cursor)
    }

    func testPlaylistShade() {
        let sz = CGSize(width: 275, height: 14)
        func pl(_ x: CGFloat, _ y: CGFloat) -> CursorName {
            CursorRegion.name(at: CGPoint(x: x, y: y), window: .playlist, size: sz, shaded: true)
        }
        XCTAssertEqual(pl(268, 6), .pclose)             // shadeCloseButton (264..273)
        XCTAssertEqual(pl(258, 6), .pwinbut)            // shadeRestoreButton (254..263)
        XCTAssertEqual(pl(274, 13), .pwssize)           // resize grip only (not a button)
        XCTAssertEqual(pl(100, 6), .pwsnorm)
    }
}

final class CursorControllerTests: XCTestCase {
    final class FakeHost: CursorHost {
        var kind: WindowKind = .main
        var contentSize = Layout.mainSize
        var isShaded = false
        var point: CGPoint? = CGPoint(x: 120, y: 6)   // titlebar
        var frontmost = true
        func pointInContent() -> CGPoint? { point }
        func isFrontmostUnderPointer() -> Bool { frontmost }
    }
    final class CursorSkin: Skin {
        // minimal Skin conformance delegating to DefaultSkin except cursor().
        let base = DefaultSkin()
        var name: String { "cursorskin" }
        var playlistColors: PlaylistColors { base.playlistColors }
        var visualizerColors: [NSColor] { base.visualizerColors }
        var eqLineColors: [NSColor] { base.eqLineColors }
        var eqPreampLineColor: NSColor { base.eqPreampLineColor }
        func image(_ id: SpriteID) -> NSImage? { base.image(id) }
        func renderLCDText(_ s: String) -> NSImage { base.renderLCDText(s) }
        func regionPolygons(_ s: RegionSection) -> [[CGPoint]]? { nil }
        var titleAnim: AnimatedCursor
        var normalAnim: AnimatedCursor
        init() {
            let s2 = { (v: UInt8) in CursorStep(image: CURDecoder.decode(CursorFixtures.solidICO(v))!, duration: 0.1) }
            titleAnim = AnimatedCursor(steps: [s2(10), s2(20)])!
            normalAnim = AnimatedCursor(steps: [s2(30), s2(40)])!
        }
        func cursor(_ n: CursorName) -> AnimatedCursor? {
            switch n { case .titlebar: return titleAnim; case .normal: return normalAnim; default: return nil }
        }
    }

    private func makeController(_ clock: @escaping () -> TimeInterval,
                                _ record: @escaping (NSCursor) -> Void) -> CursorController {
        CursorController(now: clock, setCursor: record, schedule: { _, _ in })
    }

    func testContinuousSameRegionDoesNotRestartAnimation() {
        var t: TimeInterval = 0
        var sets: [NSCursor] = []
        let c = makeController({ t }, { sets.append($0) })
        c.skin = CursorSkin()
        let host = FakeHost()
        c.enter(host)
        t = 0.0;  c.tick()          // titlebar step 0
        t = 0.15; c.tick()          // elapsed 0.15 -> step 1 (NOT reset to step 0)
        XCTAssertGreaterThanOrEqual(sets.count, 2)
        XCTAssertNotEqual(sets.first, sets.last)   // advanced, not pinned to frame 0
    }

    func testChangeOnlySet() {
        var t: TimeInterval = 0
        var sets: [NSCursor] = []
        let c = makeController({ t }, { sets.append($0) })
        c.skin = CursorSkin()
        let host = FakeHost()
        c.enter(host)
        c.tick(); let n = sets.count
        c.tick()                    // same time, same frame -> no new set
        XCTAssertEqual(sets.count, n)
    }

    func testRegionChangeResetsClock() {
        var t: TimeInterval = 0
        var sets: [NSCursor] = []
        let c = makeController({ t }, { sets.append($0) })
        c.skin = CursorSkin()
        let host = FakeHost()
        c.enter(host)
        t = 0.15; host.point = CGPoint(x: 120, y: 6); c.tick()   // titlebar, elapsed .15 -> step1
        host.point = CGPoint(x: 50, y: 95); c.tick()             // now normal region -> step0 (clock reset)
        XCTAssertEqual(sets.last, c.skinAsCursorSkin.normalAnim.cursor(atElapsed: 0))
    }

    func testResignActiveDropsCursorAndStaleExitIgnored() {
        var t: TimeInterval = 0
        var sets: [NSCursor] = []
        let c = makeController({ t }, { sets.append($0) })
        c.skin = CursorSkin()
        let host = FakeHost()
        c.enter(host)
        t = 0.0;  c.tick()
        let stale = FakeHost()
        c.exit(stale)                      // exit from a host we never entered -> ignored
        t = 0.15; c.tick()                 // clock advanced -> a NEW frame is set (still active)
        XCTAssertGreaterThanOrEqual(sets.count, 2)
        let beforeResign = sets.count
        c.appResignedActive()              // paused; system reclaims cursor
        t = 0.30; c.tick()                 // clock advanced but paused -> NO set
        XCTAssertEqual(sets.count, beforeResign)
        // Real exit restores the arrow.
        c.appBecameActive()
        c.exit(host)
        XCTAssertEqual(sets.last, NSCursor.arrow)
    }
}

// Helper accessor for the region-change test.
extension CursorController {
    var skinAsCursorSkin: CursorControllerTests.CursorSkin { skin as! CursorControllerTests.CursorSkin }
}
