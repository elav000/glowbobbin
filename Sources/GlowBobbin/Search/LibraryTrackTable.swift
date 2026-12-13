import AppKit

/// Columns and cells shared by the Songs browser and album track listings.
enum LibraryTrackTable {
    /// Jellyfin's audio catalog supplies these fields. BPM and musical key
    /// are local tag reads, and Source repeats the selected server.
    private static let remoteColumns: Set<String> = [
        "art", "title", "artist", "album", "albumArtist", "trackNo", "discNo",
        "year", "genre", "duration", "bitrate", "sampleRate", "bitDepth",
        "channels", "codec", "size"
    ]
    private static let columns: [(id: String, title: String, width: CGFloat, visible: Bool)] = [
        ("art", "", 32, true), ("title", "Title", 220, true),
        ("artist", "Artist", 160, true), ("source", "Source", 155, true),
        ("album", "Album", 170, true), ("albumArtist", "Album Artist", 80, false),
        ("trackNo", "Track #", 55, false), ("discNo", "Disc #", 50, false),
        ("year", "Year", 50, false), ("genre", "Genre", 80, false),
        ("duration", "Duration", 70, true), ("bpm", "BPM", 50, false),
        ("key", "Key", 45, false), ("bitrate", "Bitrate", 70, false),
        ("sampleRate", "Sample Rate", 85, false), ("bitDepth", "Bit Depth", 70, false),
        ("channels", "Channels", 65, false), ("codec", "Format", 60, false),
        ("size", "Size", 70, false)
    ]

    static func configure(_ table: NSTableView, compact: Bool = false,
                          remotePicker: Bool = false, remoteDetail: Bool = false) {
        let compactColumns: Set<String> = ["title", "source", "trackNo", "duration"]
        let pickerColumns: Set<String> = ["art", "title", "artist", "album", "trackNo", "year", "duration"]
        let detailColumns: Set<String> = ["title", "trackNo", "duration"]
        for definition in columns where !(remotePicker || remoteDetail) ||
            (remoteColumns.contains(definition.id) && (!remoteDetail || definition.id != "art")) {
            let column = NSTableColumn(identifier: .init(definition.id))
            column.title = definition.title
            column.width = remoteDetail && definition.id == "title" ? 250 :
                (compact && definition.id == "title" ? 180 : definition.width)
            column.isHidden = remoteDetail ? !detailColumns.contains(definition.id) :
                (remotePicker ? !pickerColumns.contains(definition.id) :
                (compact ? !compactColumns.contains(definition.id) : !definition.visible))
            if definition.id == "art" {
                column.resizingMask = []
                column.minWidth = definition.width
                column.maxWidth = definition.width
            } else {
                column.resizingMask = .userResizingMask
                if definition.id == "source" { column.minWidth = 145 }
                column.sortDescriptorPrototype = NSSortDescriptor(key: definition.id, ascending: true)
            }
            table.addTableColumn(column)
        }
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 32
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    }

    static func columnMenu(for table: NSTableView) -> NSMenu {
        let menu = NSMenu()
        for column in table.tableColumns where column.identifier.rawValue != "art" {
            let item = ClosureMenuItem(title: column.title) { [weak table, weak column] in
                guard let table, let column else { return }
                column.isHidden.toggle()
                table.headerView?.menu = columnMenu(for: table)
            }
            item.state = column.isHidden ? .off : .on
            menu.addItem(item)
        }
        return menu
    }

    static func cell(for row: LibraryRow, columnID: String, in table: NSTableView,
                     owner: AnyObject, sourceNames: [UUID: String],
                     artwork: LibraryArtworkResolver) -> NSView {
        if columnID == "art" {
            let cell = table.makeView(withIdentifier: LibraryArtCell.reuseID, owner: owner)
                as? LibraryArtCell ?? LibraryArtCell()
            cell.identifier = LibraryArtCell.reuseID
            if cell.representedPath != row.path { cell.imageView.image = nil }
            cell.representedPath = row.path
            let maxPixel = 28 * (table.window?.backingScaleFactor ?? 2)
            if let image = artwork.cachedThumbnail(for: row, maxPixel: maxPixel) {
                cell.imageView.image = image
            }
            let box = TrackTableWeakBox(cell)
            Task.detached(priority: .utility) {
                guard let image = await artwork.thumbnail(for: row, maxPixel: maxPixel) else { return }
                await MainActor.run {
                    guard let cell = box.value, cell.representedPath == row.path else { return }
                    cell.imageView.image = image
                }
            }
            return cell
        }
        if columnID == "source" {
            let cell = table.makeView(withIdentifier: LibrarySourceCell.reuseID, owner: owner)
                as? LibrarySourceCell ?? LibrarySourceCell()
            cell.identifier = LibrarySourceCell.reuseID
            if case .jellyfin(let sourceID, _) = row.remoteReference {
                let downloaded = row.remoteReference.flatMap { JellyfinDownloads.shared.localURL(for: $0) } != nil
                cell.icon.image = downloaded ? NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Downloaded") : JellyfinBrandIcon.image
                cell.label.stringValue = sourceNames[sourceID] ?? "Jellyfin"
                cell.toolTip = downloaded ? "Downloaded · Plays from this Mac" : "Streams from Jellyfin"
            } else {
                cell.icon.image = NSImage(systemSymbolName: "internaldrive", accessibilityDescription: "Local")
                cell.label.stringValue = "Local"
                cell.toolTip = nil
            }
            return cell
        }
        let cell = table.makeView(withIdentifier: LibraryTextCell.reuseID, owner: owner)
            as? LibraryTextCell ?? LibraryTextCell()
        cell.identifier = LibraryTextCell.reuseID
        cell.label.stringValue = text(for: row, columnID: columnID, sourceNames: sourceNames)
        return cell
    }

    private static func text(for row: LibraryRow, columnID: String,
                             sourceNames: [UUID: String]) -> String {
        switch columnID {
        case "title": return row.title ?? row.filename
        case "artist": return row.artist ?? ""
        case "source":
            if case .jellyfin(let sourceID, _) = row.remoteReference {
                return sourceNames[sourceID] ?? "Jellyfin"
            }
            return "Local"
        case "album": return row.album ?? ""
        case "albumArtist": return row.albumArtist ?? ""
        case "trackNo": return row.trackNo.map(String.init) ?? ""
        case "discNo": return row.discNo.map(String.init) ?? ""
        case "year": return row.year.map(String.init) ?? ""
        case "genre": return row.genre ?? ""
        case "duration":
            guard let seconds = row.duration, seconds > 0 else { return "" }
            return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
        case "bpm":
            return row.bpm.map { $0 == $0.rounded() ? "\(Int($0))" : String(format: "%.1f", $0) } ?? ""
        case "key": return row.key ?? ""
        case "bitrate": return row.bitrate.map { "\($0) kbps" } ?? ""
        case "sampleRate": return row.sampleRate.map { String(format: "%.1f kHz", Double($0) / 1000) } ?? ""
        case "bitDepth": return row.bitDepth.map { "\($0)-bit" } ?? ""
        case "channels":
            switch row.channels {
            case 1: return "Mono"
            case 2: return "Stereo"
            case let value?: return "\(value) ch"
            default: return ""
            }
        case "codec": return row.codec ?? ""
        case "size":
            guard row.size > 0 else { return "" }
            let mb = Double(row.size) / 1_048_576
            return mb < 10 ? String(format: "%.1f MB", mb) : String(format: "%.0f MB", mb)
        default: return ""
        }
    }
}

private final class LibrarySourceCell: NSView {
    static let reuseID = NSUserInterfaceItemIdentifier("LibrarySourceCell")
    let icon = NSImageView()
    let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class TrackTableWeakBox<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T?) { self.value = value }
}
