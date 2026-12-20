import MarkdownUI
import SwiftUI

/// A Markdown tab's content: the file, rendered read-only by MarkdownUI. It reads
/// the file again whenever `AppModel.markdownVersions` reports a change on disk.
struct MarkdownDocumentView: View {
    let tab: WorkTab
    let model: AppModel

    /// The file's text, or nil when it cannot be read.
    @State private var text: String?
    @State private var loaded = false
    @AppStorage(AppSettings.markdownWebImages) private var webImages = true

    private var file: URL? { tab.markdownFile.map { URL(fileURLWithPath: $0) } }

    private struct Load: Equatable {
        let tabID: UUID
        let version: Int
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                if let file {
                    Text((file.path as NSString).abbreviatingWithTildeInPath)
                        .font(Theme.Typography.path)
                        .foregroundStyle(Theme.Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let text, let folder = file?.deletingLastPathComponent() {
                    Markdown(text, baseURL: folder, imageBaseURL: folder)
                        // GitHub's text background, white or near black, gives way to the tab's own.
                        .markdownTheme(
                            .gitHub.text {
                                BackgroundColor(nil)
                                FontSize(16)
                            }
                        )
                        .markdownImageProvider(MarkdownImageProvider(loadsWeb: webImages))
                        .markdownInlineImageProvider(MarkdownImageProvider(loadsWeb: webImages))
                        .textSelection(.enabled)
                } else if loaded {
                    Text(L10n.previewUnreadable).foregroundStyle(Theme.Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.page)
        }
        .background(Theme.Palette.content)
        .environment(
            \.openURL,
            OpenURLAction { url in
                model.openDocumentLink(url, fromTab: tab.id)
                return .handled
            }
        )
        .task(id: Load(tabID: tab.id, version: model.markdownVersions[tab.id] ?? 0)) {
            guard let file else { return }
            let read = await Task.detached { try? String(contentsOf: file, encoding: .utf8) }.value
            // A newer change cancelled this read; its text is older than the newer read's.
            guard !Task.isCancelled else { return }
            text = read
            loaded = true
        }
    }
}
