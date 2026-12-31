import Combine
import SwiftUI
import MarkdownCore
import MarkdownViewSwiftUI
import MarkdownLiveEditor

/// The ways to write a file here, as in the journal.
enum EditorMode: String, CaseIterable, Identifiable {
    /// The engine's Live editor: the whole file in one text view.
    case live
    /// The engine's block editor.
    case blocks
    case source

    var id: Self { self }

    var title: String {
        switch self {
        case .live: return "Live"
        case .blocks: return "Blocks"
        case .source: return "Source"
        }
    }

    var symbol: String {
        switch self {
        case .live: return "square.and.pencil"
        case .blocks: return "square.stack.3d.up"
        case .source: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// Where the Live editor's caret and page are. A class, so that following them
/// draws nothing again.
@MainActor
private final class LivePlace {
    /// In UTF-8 offsets.
    var caret: Range<Int>?
    var distance: CGFloat?
}

/// One Markdown file, in the Live editor, the block editor or as source.
///
/// The engine's `MarkdownDocumentModel` holds the text while the file is open;
/// all three work on that one model, so switching between them has no second
/// copy to reconcile. The file follows the model, a moment behind (see
/// `pushToFile`), and the model follows the file when it changes underneath --
/// a revert, or the document's own undo.
struct EditorScreen: View {

    @Binding var file: MarkdownFile
    /// Where the file is, for pictures written as paths relative to it.
    let fileURL: URL?

    @StateObject private var model: MarkdownDocumentModel

    @State private var mode = EditorMode.live
    /// The caret the next view opens with, the keyboard up: a UTF-8 offset.
    @State private var openingCaret: Int?
    /// The Live and the source editor as the toolbar sees them. In plain state,
    /// so that what they report on every keystroke does not redraw the file.
    @State private var live = LiveEditorHandle()
    @State private var source = SourceEditorHandle()
    @State private var livePlace = LivePlace()
    @State private var isShowingSettings = false

    @AppStorage(SourceEditorSettings.showsLineNumbersKey) private var showsLineNumbers = true
    @AppStorage(SourceEditorSettings.wrapsLinesKey) private var wrapsLines = true
    /// On top of the system's text size, for every view.
    @AppStorage("textScale") private var textScale = 1.0
    /// How much Markdown the Live editor shows around the cursor.
    @AppStorage("live.reveal") private var liveReveal = LiveSyntaxReveal.block.rawValue

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    init(file: Binding<MarkdownFile>, fileURL: URL?) {
        _file = file
        self.fileURL = fileURL
        _model = StateObject(wrappedValue: MarkdownDocumentModel(file.wrappedValue.text))
    }

    var body: some View {
        content
            // In the block editor: the block being edited drawn styled, its
            // syntax hidden.
            .environment(\.markdownLiveEditing, true)
            .environment(\.markdownTextScale, textScale)
            .environment(\.markdownImageResolver, imageResolver)
            // For the Format and Insert menus in the menu bar (Mac, iPad).
            .focusedSceneObject(mode == .live ? live : nil)
            .toolbar {
                if mode == .live {
                    ToolbarItemGroup(placement: .primaryAction) {
                        LiveControls(live: live, showsFormat: isWide)
                    }
                }
                // Not `.principal`: on iPhone that is the document's title,
                // whose menu (rename, move, ...) a picker there would sit on.
                ToolbarItemGroup(placement: .primaryAction) {
                    shareButton
                    settingsButton
                    modePicker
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
        switch mode {
        case .live:
            MarkdownLiveEditor(
                text: text,
                theme: model.baseTheme,
                syntaxReveal: LiveSyntaxReveal(rawValue: liveReveal) ?? .block,
                pictures: { [resolver = imageResolver] source in
                    guard let url = resolver.url(source) else { return nil }
                    return try? Data(contentsOf: url)
                },
                initialSelection: openingCaret.map { $0 ..< $0 },
                onSelectionChange: { [livePlace] in livePlace.caret = $0 },
                handle: live,
                onLinkTap: { url in follow(url) },
                initialScrollOffset: model.viewOffset,
                initialAnchor: model.viewAnchor,
                onScrollChange: { [livePlace] in livePlace.distance = $0 }
            )
        case .blocks:
            MarkdownEditorView(model, onLinkTap: { url in follow(url) }) { actions in
                MarkdownToolbar(actions)
            }
        case .source:
            SourceEditorView(
                text: text,
                handle: source,
                initialCaret: openingCaret.map { SourceOffsets.utf16(fromUTF8: $0, in: model.text) },
                initialAnchor: model.viewAnchor.map { SourceOffsets.utf16(fromUTF8: $0, in: model.text) },
                showsLineNumbers: showsLineNumbers,
                wrapsLines: wrapsLines,
                fontScale: textScale
            )
        }
    }

    /// The one text all three write to.
    private var text: Binding<String> {
        Binding(
            get: { model.text },
            set: { _ = model.setText($0) }
        )
    }

    /// Whether the toolbar has room for the formatting. An iPhone has it on the
    /// keyboard's bar.
    private var isWide: Bool {
        #if os(iOS)
        return horizontalSizeClass == .regular
        #else
        return true
        #endif
    }

    private var modePicker: some View {
        Menu {
            Picker("Editor", selection: Binding(get: { mode }, set: { show($0) })) {
                ForEach(EditorMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(mode.title, systemImage: mode.symbol)
        }
        .help("Live editor, block editor or Markdown source")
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
        .help("Text size and editor options")
        .popover(isPresented: $isShowingSettings) {
            SettingsView(
                showsLineNumbers: $showsLineNumbers,
                wrapsLines: $wrapsLines,
                textScale: $textScale,
                liveReveal: $liveReveal
            )
            .presentationCompactAdaptation(.popover)
        }
    }

    // MARK: - Switching

    /// Shows the file another way, at the same place: with the caret on the same
    /// character where it was being typed in, and otherwise with the same
    /// paragraph at the top. As the journal's `DocumentEditorView.show(_:)`.
    private func show(_ next: EditorMode) {
        guard next != mode else { return }
        let caret = caretInUse
        switch mode {
        case .live:
            model.viewAnchor = live.anchor
            model.viewOffset = livePlace.distance
        case .source:
            model.viewAnchor = source.anchor.map { SourceOffsets.utf8(fromUTF16: $0, in: model.text) }
        case .blocks:
            // Anything half-typed in a block goes into the text first.
            model.endEditing()
        }
        openingCaret = caret
        if next == .blocks, let caret { model.requestEditing(atOffset: caret) }
        mode = next
    }

    /// Where the file is being typed in, as a UTF-8 offset; nil while it is only
    /// being looked at.
    private var caretInUse: Int? {
        switch mode {
        case .live: return live.isEditing ? livePlace.caret?.lowerBound : nil
        case .blocks: return model.editingCaret
        case .source: return source.caret.map { SourceOffsets.utf8(fromUTF16: $0, in: model.text) }
        }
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

/// What the Live editor can do where its caret is, for the window's toolbar.
private struct LiveControls: View {
    @ObservedObject var live: LiveEditorHandle
    let showsFormat: Bool

    var body: some View {
        #if os(iOS)
        Button { live.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
            .disabled(!live.canUndo)
        Button { live.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
            .disabled(!live.canRedo)
        #endif
        if showsFormat {
            Menu {
                LiveMenuItems(.format, handle: live)
            } label: {
                Label("Format", systemImage: "textformat")
            }
            .help("Format the text where the cursor is")
            Menu {
                LiveMenuItems(.insert, handle: live)
            } label: {
                Label("Insert", systemImage: "plus")
            }
            .help("Insert where the cursor is")
        }
    }
}

/// Text size, and the Live and the source editor's switches.
private struct SettingsView: View {
    @Binding var showsLineNumbers: Bool
    @Binding var wrapsLines: Bool
    @Binding var textScale: Double
    @Binding var liveReveal: LiveSyntaxReveal.RawValue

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
            Picker("Show Markdown", selection: $liveReveal) {
                Text("Whole Paragraph").tag(LiveSyntaxReveal.block.rawValue)
                Text("At the Cursor").tag(LiveSyntaxReveal.caret.rawValue)
            }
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
