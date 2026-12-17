import AppKit

/// Opens or reveals a clicked link. When the click asks first, an alert shows the real
/// target and the app that opens it.
@MainActor
enum LinkConfirmation {
    static func perform(_ action: GhosttyRuntime.LinkAction, confirm: Bool, window: NSWindow?) {
        guard case let (alert, run)? = prepare(action) else { return }
        guard confirm else { return run() }
        // With no window, or another sheet already showing, the click does nothing.
        guard let window, window.attachedSheet == nil else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { run() }
        }
    }

    /// The alert for a link, and what its default button does.
    private static func prepare(_ action: GhosttyRuntime.LinkAction) -> (NSAlert, () -> Void)? {
        let alert = NSAlert()
        let run: () -> Void
        switch action {
        case .ignore:
            return nil
        case .reveal(let file):
            alert.messageText = L10n.fileRevealTitle
            alert.informativeText = file.path + "\n" + L10n.fileRevealBody
            alert.addButton(withTitle: L10n.showInFinder)
            run = { reveal(file) }
        case .open(let url), .preview(let url):
            let app = NSWorkspace.shared.urlForApplication(toOpen: url)
            let isFolder = url.isFileURL && (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let target = url.isFileURL ? url.path : url.absoluteString
            switch (url.isFileURL, app) {
            case (false, nil):
                alert.messageText = L10n.linkOpenTitle
                alert.informativeText = target + "\n" + L10n.linkNoAppBody
                alert.addButton(withTitle: L10n.ok)
                return (alert, {})
            case (true, nil) where !isFolder:
                alert.messageText = L10n.fileRevealTitle
                alert.informativeText = target + "\n" + L10n.fileNoAppBody
                alert.addButton(withTitle: L10n.showInFinder)
                run = { reveal(url) }
            default:
                alert.messageText =
                    !url.isFileURL ? L10n.linkOpenTitle : isFolder ? L10n.folderOpenTitle : L10n.fileOpenTitle
                let name = app.map { $0.deletingPathExtension().lastPathComponent } ?? "Finder"
                alert.informativeText = target + "\n" + L10n.linkOpensIn(name)
                alert.addButton(withTitle: L10n.open)
                run = { NSWorkspace.shared.open(url) }
            }
        }
        alert.addButton(withTitle: L10n.cancel)
        return (alert, run)
    }

    private static func reveal(_ file: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([file])
    }
}
