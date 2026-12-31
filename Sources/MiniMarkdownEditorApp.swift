import SwiftUI
import MarkdownLiveEditor

/// A document app for one Markdown file at a time: SwiftyMarkdownView with
/// nothing of the journal around it.
@main
struct MiniMarkdownEditorApp: App {
    var body: some Scene {
        DocumentGroup(newDocument: MarkdownFile()) { configuration in
            EditorScreen(file: configuration.$document, fileURL: configuration.fileURL)
        }
        .commands {
            // Find, and the Live editor's Format and Insert menus.
            TextEditingCommands()
            LiveFormatCommands()
        }
    }
}
