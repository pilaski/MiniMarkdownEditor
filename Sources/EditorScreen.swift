import Combine
import SwiftUI
import MarkdownCore
import MarkdownViewSwiftUI

/// One Markdown file, in the engine's formatted editor or as source.
///
/// The engine's `MarkdownDocumentModel` holds the text while the file is open;
/// both views work on that one model, so switching between them has no second
/// copy to reconcile. The file follows the model, a moment behind (see
/// `pushToFile`), and the model follows the file when it changes underneath --
/// a revert, or the document's own undo.
struct EditorScreen: View {

    @Binding var file: MarkdownFile
    /// Where the file is, for pictures written as paths relative to it.
    let fileURL: URL?

    @StateObject private var model: MarkdownDocumentModel

    @State private var isShowingSource = false
    @State private var isShowingSettings = false

    @AppStorage(SourceEditorSettings.showsLineNumbersKey) private var showsLineNumbers = true
    @AppStorage(SourceEditorSettings.wrapsLinesKey) private var wrapsLines = true
    /// On top of the system's text size, for both views.
    @AppStorage("textScale") private var textScale = 1.0
    /// Where the source opens its caret: where the block editor's was.
    @State private var sourceOpening: NSRange?
    /// Where the source's caret is, so going back to editing opens that line.
    @State private var sourceSelection: NSRange?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(file: Binding<MarkdownFile>, fileURL: URL?) {
        _file = file
        self.fileURL = fileURL
        _model = StateObject(wrappedValue: MarkdownDocumentModel(file.wrappedValue.text))
    }

    var body: some View {
        content
            // The formatted editor: the block being edited drawn styled, its
            // syntax hidden.
            .environment(\.markdownLiveEditing, true)
            .environment(\.markdownTextScale, textScale)
            .environment(\.markdownImageResolver, imageResolver)
            .toolbar {
                // Not `.principal`: on iPhone that is the document's title,
                // whose menu (rename, move, ...) a picker there would sit on.
                ToolbarItemGroup(placement: .primaryAction) {
                    shareButton
                    settingsButton
                    sourceButton
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .frame(minWidth: 480, minHeight: 400)
            #endif
            // The model's changes go to the file a moment after the last
            // one: each write is a step on the document's undo stack and a
            // copy of the text, which is not worth paying on every keystroke.
            .onReceive(model.objectWillChange.debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in
                pushToFile()
            }
            .onChange(of: file.text) { _, text in
                guard text != model.text else { return }
                _ = model.setText(text)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { pushToFile() }
            }
            .onDisappear { pushToFile() }
    }

    @ViewBuilder
    private var content: some View {
        if isShowingSource {
            SourceEditorView(
                text: Binding(
                    get: { model.text },
                    set: { _ = model.setText($0) }
                ),
                initialSelection: sourceOpening,
                showsLineNumbers: showsLineNumbers,
                wrapsLines: wrapsLines,
                fontScale: textScale,
                onSelectionChange: { sourceSelection = $0 }
            )
        } else {
            MarkdownEditorView(model, onLinkTap: { url in follow(url) }) { actions in
                MarkdownToolbar(actions)
            }
        }
    }

    private var sourceButton: some View {
        Button {
            toggleSource()
        } label: {
            Label(
                isShowingSource ? "Formatted" : "Source",
                systemImage: isShowingSource ? "doc.richtext" : "chevron.left.forwardslash.chevron.right"
            )
        }
        .help(isShowingSource ? "Show the formatted editor" : "Show the Markdown source")
    }

    /// The text as it is now -- not as last saved -- as a `.md` file.
    private var shareButton: some View {
        ShareLink(
            item: MarkdownExport(text: model.text, name: fileName),
            preview: SharePreview(fileName)
        ) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    private var fileName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    private var settingsButton: some View {
        Button {
            isShowingSettings = true
        } label: {
            Label("Settings", systemImage: "textformat.size")
        }
        .help("Text size and source options")
        .popover(isPresented: $isShowingSettings) {
            SettingsView(
                showsLineNumbers: $showsLineNumbers,
                wrapsLines: $wrapsLines,
                textScale: $textScale
            )
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: - Switching

    /// Carries the caret between the formatted editor and the source,
    /// converted between the engine's UTF-8 offsets and the text view's
    /// UTF-16 ones.
    private func toggleSource() {
        let text = model.text
        if isShowingSource {
            if let caret = sourceSelection {
                model.requestEditing(atOffset: SourceOffsets.utf8(fromUTF16: caret.location, in: text))
            }
        } else {
            sourceOpening = model.editingCaret.map { caret in
                NSRange(location: SourceOffsets.utf16(fromUTF8: caret, in: text), length: 0)
            }
            sourceSelection = sourceOpening
            // Anything half-typed in a block goes into the text first.
            model.endEditing()
        }
        isShowingSource.toggle()
    }

    // MARK: - The file

    private func pushToFile() {
        let text = model.text
        if file.text != text { file.text = text }
    }

    private func follow(_ url: URL) {
        if url.scheme == nil, let base = fileURL?.deletingLastPathComponent() {
            openURL(base.appendingPathComponent(url.path))
        } else {
            openURL(url)
        }
    }

    /// Absolute URLs as the engine's default takes them, and paths relative
    /// to the file beside it.
    private var imageResolver: MarkdownImageResolver {
        let folder = fileURL?.deletingLastPathComponent()
        return MarkdownImageResolver { source in
            if let url = MarkdownImageResolver.absoluteOnly.url(source) { return url }
            guard let folder, URL(string: source)?.scheme == nil else { return nil }
            return folder.appendingPathComponent(source.removingPercentEncoding ?? source)
        }
    }
}

/// Text size and the source view's switches.
private struct SettingsView: View {
    @Binding var showsLineNumbers: Bool
    @Binding var wrapsLines: Bool
    @Binding var textScale: Double

    private static let scales = [0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6, 1.8, 2.0]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Text Size")
                Spacer()
                Button {
                    step(-1)
                } label: {
                    Image(systemName: "textformat.size.smaller")
                        .frame(width: 32, height: 28)
                }
                .disabled(textScale <= Self.scales.first!)
                Text("\(Int((textScale * 100).rounded())) %")
                    .monospacedDigit()
                    .frame(minWidth: 52)
                    .onTapGesture { textScale = 1 }
                Button {
                    step(1)
                } label: {
                    Image(systemName: "textformat.size.larger")
                        .frame(width: 32, height: 28)
                }
                .disabled(textScale >= Self.scales.last!)
            }
            .buttonStyle(.bordered)
            Divider()
            #if os(iOS)
            Toggle("Line Numbers", isOn: $showsLineNumbers)
            #endif
            Toggle("Wrap Lines", isOn: $wrapsLines)
        }
        .padding()
        .frame(width: 300)
    }

    /// To the next size in the list, from wherever the current one is.
    private func step(_ direction: Int) {
        let next = direction > 0
            ? Self.scales.first { $0 > textScale + 0.001 }
            : Self.scales.last { $0 < textScale - 0.001 }
        if let next { textScale = next }
    }
}

/// The document's text for the share sheet: a Markdown file where the
/// receiver takes files, plain text where it takes only text.
private struct MarkdownExport: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .markdown) { Data($0.text.utf8) }
            .suggestedFileName { "\($0.name).md" }
        ProxyRepresentation(exporting: \.text)
    }
}
