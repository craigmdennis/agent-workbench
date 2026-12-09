import AppKit
import UniformTypeIdentifiers

/// What the terminal reads from the pasteboard, ported from the Ghostty macOS
/// app's `NSPasteboard+Extension.swift` and `Ghostty.Shell.swift` (MIT, at
/// pinned commit cf5519b22f91), plus the pasted-image file.
extension NSPasteboard {
    /// Copied files as their escaped paths, joined by spaces, or else the
    /// text. A file copied in Finder pastes its full path, which Claude
    /// attaches when it is an image.
    func terminalString() -> String? {
        let strings = (pasteboardItems ?? []).compactMap { item in
            if let plist = item.propertyList(forType: .fileURL),
                let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL) as URL?,
                url.isFileURL
            {
                return TerminalPasteboard.escape(url.path)
            }
            return item.string(forType: .string)
        }
        return strings.isEmpty ? nil : strings.joined(separator: " ")
    }

    private var fileURLs: [URL] {
        (pasteboardItems ?? []).compactMap { item in
            guard let plist = item.propertyList(forType: .fileURL),
                let url = NSURL(pasteboardPropertyList: plist, ofType: .fileURL) as URL?,
                url.isFileURL
            else { return nil }
            return url
        }
    }

    /// The data for a MIME type a program asked for: the terminal string for
    /// `text/plain`, copied files for `text/uri-list`, anything else through UTType.
    func terminalData(forMime mime: String) -> Data? {
        switch mime {
        case "text/plain":
            return terminalString().map { Data($0.utf8) }
        case "text/uri-list":
            let urls = fileURLs
            return urls.isEmpty ? nil : Data(urls.map { $0.absoluteString + "\r\n" }.joined().utf8)
        default:
            let type =
                UTType(mimeType: mime).map { NSPasteboard.PasteboardType($0.identifier) }
                ?? NSPasteboard.PasteboardType(mime)
            return data(forType: type)
        }
    }

    /// The MIME types on the pasteboard, from its declared types only, so no
    /// data is read. Copied files count as `text/plain` and `text/uri-list`.
    func terminalMimes() -> [String] {
        let types = self.types ?? []
        let mime: (NSPasteboard.PasteboardType) -> String? = { type in
            guard let mime = UTType(type.rawValue)?.preferredMIMEType else { return nil }
            return mime == "text/plain;charset=utf-8" ? "text/plain" : mime
        }
        let hasFile = types.contains(.fileURL)
        var result: [String] = []
        if hasFile || types.contains(where: { mime($0) == "text/plain" }) { result.append("text/plain") }
        if hasFile { result.append("text/uri-list") }
        for type in types {
            if let m = mime(type), !result.contains(m) { result.append(m) }
        }
        return result
    }

    /// An image with no text or file beside it, such as a screenshot copied
    /// to the clipboard, as PNG data.
    var imageOnlyPNG: Data? {
        terminalString() == nil ? imagePNG : nil
    }

    /// The pasteboard's image as PNG data.
    private var imagePNG: Data? {
        guard let image = NSImage(pasteboard: self),
            let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff)
        else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    /// What a drop on the terminal types: the escaped paths of dropped files;
    /// else a dropped image, such as one dragged from a browser, as the path
    /// of a PNG holding it; else the text. Claude attaches an image path.
    /// A drop with a newline or another control character is refused, since
    /// a drop types into the terminal without Paste's unsafe-paste check.
    func terminalDropText(folder: URL = FileManager.default.temporaryDirectory) -> String? {
        let text: String?
        if types?.contains(.fileURL) == true {
            text = terminalString()
        } else if let png = imagePNG {
            text = TerminalPasteboard.imageFilePath(png: png, in: folder)
        } else {
            text = terminalString()
        }
        guard let text, text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text
    }
}

enum TerminalPasteboard {
    private static let escapeCharacters = "\\ ()[]{}<>\"'`!#$&;|*?\t"

    /// `path` with each shell-sensitive character after a backslash, for
    /// typing into a live terminal.
    static func escape(_ path: String) -> String {
        var result = path
        for char in escapeCharacters {
            result = result.replacingOccurrences(of: String(char), with: "\\\(char)")
        }
        return result
    }

    /// Writes a pasted image to a PNG in the temporary folder, and returns its
    /// escaped path. The terminal library drops an empty paste, so an image
    /// with no text pastes as this path, which Claude attaches.
    /// shortcut: the files stay until macOS clears the temporary folder; delete them on quit if they add up.
    static func imageFilePath(png: Data, in folder: URL = FileManager.default.temporaryDirectory) -> String? {
        let directory = folder.appendingPathComponent("WorkbenchPastes", isDirectory: true)
        let file = directory.appendingPathComponent("pasted-image-\(UUID().uuidString.prefix(8).lowercased()).png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: file)
        } catch {
            return nil
        }
        return escape(file.path)
    }
}
