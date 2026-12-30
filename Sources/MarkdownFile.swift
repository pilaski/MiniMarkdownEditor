import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Markdown, as Info.plist imports it.
    static let markdown = UTType(importedAs: "net.daringfireball.markdown", conformingTo: .plainText)
}

/// A Markdown file: its text, read and written as UTF-8.
struct MarkdownFile: FileDocument {

    var text: String

    init(text: String = "") {
        self.text = text
    }

    /// Markdown first; plain text too, so a `.txt` of Markdown opens as well.
    static let readableContentTypes: [UTType] = [.markdown, .plainText]
    static let writableContentTypes: [UTType] = [.markdown]

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Not UTF-8 is read as Latin-1 rather than refused: every byte is a
        // character there, so the file opens and can be looked at.
        text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
