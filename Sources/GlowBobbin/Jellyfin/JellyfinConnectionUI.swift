import AppKit

/// Passwordless server connection UI. Existing accounts reuse their saved
/// Keychain token when the same server is selected again.
enum JellyfinConnectionUI {
    static func connect(onConnected: @escaping (JellyfinSource) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Connect to Jellyfin"
        alert.informativeText = "Enter the server address or hostname. Sign-in uses Quick Connect."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "nas.example-tailnet.ts.net:8096"
        field.stringValue = JellyfinSourceStore.all().last?.serverURL.absoluteString ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let baseURL = parseServerURL(field.stringValue) else {
            showError("Enter a valid Jellyfin address, hostname, or IP address.")
            return
        }
        if let existing = JellyfinSourceStore.all().first(where: { $0.serverURL == baseURL }),
           let userID = existing.userID {
            do {
                if try JellyfinTokenStore.load(sourceID: existing.id, userID: userID) != nil {
                    onConnected(existing)
                    return
                }
            } catch {
                showError("Could not read the saved Jellyfin token from Keychain.")
                return
            }
        }
        let source = JellyfinSource(serverURL: baseURL)
        let client = JellyfinClient(source: source)
        Task {
            do {
                // A hostname and an IP address can point to the same Jellyfin
                // installation. Probe its public ID before asking for another
                // Quick Connect approval, then keep the source/playlist identity.
                let serverID = try await client.serverIdentity()
                if let existing = JellyfinSourceStore.all().first(where: {
                    $0.serverID == serverID && $0.userID != nil
                }), let userID = existing.userID {
                    let token = try JellyfinTokenStore.load(sourceID: existing.id, userID: userID)
                    if token != nil {
                        var updated = existing
                        updated.serverURL = baseURL
                        try JellyfinSourceStore.save(updated)
                        let savedSource = updated
                        await MainActor.run { onConnected(savedSource) }
                        return
                    }
                }
                let challenge = try await client.initiateQuickConnect()
                while true {
                    let action = await MainActor.run { () -> NSApplication.ModalResponse in
                        quickConnectAlert(code: challenge.code).runModal()
                    }
                    guard action == .alertFirstButtonReturn else { return }
                    do {
                        let account = try await client.finishQuickConnect(secret: challenge.secret)
                        let existing = JellyfinSourceStore.all().first {
                            $0.userID == account.user.id &&
                            ($0.serverID == serverID || $0.serverURL == baseURL)
                        }
                        let connected: JellyfinSource
                        if let existing {
                            connected = JellyfinSource(id: existing.id, serverURL: baseURL,
                                                        serverID: serverID, userID: account.user.id,
                                                        deviceID: existing.deviceID)
                        } else {
                            connected = JellyfinSource(id: source.id, serverURL: baseURL,
                                                        serverID: serverID, userID: account.user.id,
                                                        deviceID: source.deviceID)
                        }
                        try JellyfinTokenStore.save(account.accessToken,
                                                    sourceID: connected.id,
                                                    userID: account.user.id)
                        try JellyfinSourceStore.save(connected)
                        let savedSource = connected
                        await MainActor.run { onConnected(savedSource) }
                        return
                    } catch JellyfinError.authorizationPending {
                        await MainActor.run { showError("The code has not been approved yet.") }
                    } catch {
                        await MainActor.run { showError(failureMessage(error, phase: "completing Quick Connect")) }
                        return
                    }
                }
            } catch {
                await MainActor.run { showError(failureMessage(error, phase: "starting Quick Connect")) }
            }
        }
    }

    static func previewQuickConnect(code: String) {
        quickConnectAlert(code: code).runModal()
    }

    private static func quickConnectAlert(code: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Quick Connect"
        alert.informativeText = "Authorize this code in a signed-in Jellyfin client, then click Continue."
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.accessoryView = QuickConnectCodeView(code: code)
        return alert
    }

    static func parseServerURL(_ input: String) -> URL? {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return nil }
        let value = address.contains("://") ? address : "http://\(address)"
        guard var parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        // Jellyfin's browser URL ends in /web; the API base does not.
        if let web = parts.path.range(of: "/web") {
            parts.path = String(parts.path[..<web.lowerBound])
        }
        parts.fragment = nil
        parts.query = nil
        if parts.path == "/" { parts.path = "" }
        return parts.url
    }

    private static func failureMessage(_ error: Error, phase: String) -> String {
        // Never render a raw URLSession error: it can contain the temporary
        // Quick Connect secret in the failed request URL.
        switch error {
        case JellyfinError.network:
            return "Could not reach the Jellyfin server while \(phase). Check that GlowBobbin has Local Network access in macOS settings."
        case JellyfinError.httpStatus(let status):
            return "Jellyfin rejected the request while \(phase) (HTTP \(status))."
        case JellyfinError.invalidResponse:
            return "Jellyfin sent an unexpected response while \(phase)."
        case JellyfinError.keychain:
            return "Jellyfin authorized the connection, but GlowBobbin could not save its token in Keychain."
        default:
            return "Could not finish \(phase). Try again."
        }
    }

    static func askForItemID() -> String? {
        let alert = NSAlert()
        alert.messageText = "Play a Jellyfin item"
        alert.informativeText = "Enter a music item ID from Jellyfin."
        alert.addButton(withTitle: "Play")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "Item ID"
        alert.accessoryView = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let itemID = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !itemID.isEmpty,
              itemID.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) == nil else {
            showError("Enter the item ID, without a URL or access token.")
            return nil
        }
        return itemID
    }

    static func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

private final class QuickConnectCodeView: NSView {
    private let code: String
    private let copyButton = NSButton()
    private var copyGeneration = 0

    init(code: String) {
        self.code = code
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 36))

        let codeLabel = NSTextField(labelWithString: code)
        codeLabel.font = .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        codeLabel.alignment = .center
        let labelSize = codeLabel.intrinsicContentSize
        let labelWidth = min(ceil(labelSize.width), bounds.width - 38)
        let codeOrigin = (bounds.width - labelWidth - 38) / 2
        codeLabel.frame = NSRect(x: codeOrigin, y: (bounds.height - labelSize.height) / 2,
                                 width: labelWidth, height: labelSize.height)
        addSubview(codeLabel)

        copyButton.frame = NSRect(x: codeOrigin + labelWidth + 8, y: 3, width: 30, height: 30)
        copyButton.isBordered = false
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")
        copyButton.imagePosition = .imageOnly
        copyButton.toolTip = "Copy code"
        copyButton.setAccessibilityLabel("Copy Quick Connect code")
        copyButton.target = self
        copyButton.action = #selector(copyCode)
        addSubview(copyButton)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func copyCode() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(code, forType: .string) else { return }
        copyGeneration += 1
        let generation = copyGeneration
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        copyButton.toolTip = "Copied"
        copyButton.setAccessibilityLabel("Code copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.copyGeneration == generation else { return }
            self.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy code")
            self.copyButton.toolTip = "Copy code"
            self.copyButton.setAccessibilityLabel("Copy Quick Connect code")
        }
    }
}
