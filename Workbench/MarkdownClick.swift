import Foundation

/// Finds the file or folder that a clicked word names. A click opens it as a terminal link does:
/// a Markdown file in a Markdown tab, a folder or an openable file in its app, and any other file
/// revealed in Finder. An agent that takes the mouse prints its paths as plain text, so libghostty
/// reports no link for them.
enum MarkdownClick {
    /// `word` is the text under the pointer. `above` and `below` are the rows next to it,
    /// nearest first, for a path that an agent broke across rows: pass `above` only when the word
    /// starts its row, and `below` only when it ends it. A relative path is looked up in each of
    /// `folders`. The longest join that names a file is used, because the end of a broken path can
    /// name another file by itself.
    static func file(word: String, above: [String], below: [String], folders: [String]) -> URL? {
        guard !word.allSatisfy(\.isWhitespace) else { return nil }
        let heads = joins(above, piece: \.last) { $1 + $0 }
        let tails = joins(below, piece: \.first) { $0 + $1 }
        for head in heads.reversed() {
            for tail in tails.reversed() {
                if let file = file(path: head + word + tail, folders: folders) { return file }
            }
        }
        return nil
    }

    /// Whether `row` belongs to the agent's prompt, where a click places the cursor. The terminal's
    /// cursor is in the prompt, and Claude Code draws a line above it: the rows below that line are
    /// the prompt and its footer, and the files an `@` suggests are the "+" rows directly above the
    /// line. With no line, only the cursor's row is the prompt. `rows` is the whole viewport.
    static func isInput(row: Int, cursorRow: Int, rows: [String]) -> Bool {
        let texts = rows.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let line = texts.prefix(max(cursorRow, 0)).lastIndex(where: { $0.hasPrefix("──") }) else {
            return row == cursorRow
        }
        return row >= line || texts[row..<line].allSatisfy { $0.hasPrefix("+ ") }
    }

    /// The text that can continue a path over the next rows: none, one row's piece, two rows' pieces.
    private static func joins(
        _ rows: [String],
        piece: ([Substring]) -> Substring?,
        join: (String, String) -> String
    ) -> [String] {
        var texts = [""]
        for row in rows {
            let text = row.trimmingCharacters(in: .whitespaces)
            guard let part = piece(text.split(separator: " ")) else { break }
            texts.append(join(texts[texts.count - 1], String(part)))
            // The path goes on only through a row that holds nothing else.
            if part.count != text.count { break }
        }
        return texts
    }

    /// Punctuation that can touch a path, in a sentence, a quote or a tool call's row.
    private static let marks = CharacterSet(charactersIn: "@*`'\"()[]{}<>,;:!?")

    private static func file(path text: String, folders: [String]) -> URL? {
        var path = text.trimmingCharacters(in: marks)
        while path.hasSuffix(".") { path.removeLast() }
        path = path.trimmingCharacters(in: marks)
        // A bare word that names a folder is an ordinary word, such as "docs" in a sentence. A slash
        // or a dot marks a path; a bare word that names a file, such as Dockerfile, is a path too.
        let looksLikePath = path.contains("/") || path.contains(".")
        let isAbsolute = path.hasPrefix("/") || path.hasPrefix("~")
        for candidate in isAbsolute ? [path] : folders.map({ $0 + "/" + path }) {
            let file: URL
            switch GhosttyRuntime.linkAction(candidate) {
            case .open(let url), .preview(let url), .reveal(let url): file = url
            case .ignore: continue
            }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else { continue }
            if looksLikePath || !isFolder.boolValue { return file }
        }
        return nil
    }
}
