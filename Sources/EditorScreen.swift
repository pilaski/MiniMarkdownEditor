import Combine
import SwiftUI
import MarkdownCore
import MarkdownViewSwiftUI
import MarkdownLiveEditor

/// The ways to write a file here, as in the journal.
enum EditorMode: String, CaseIterable, Identifiable {
    /// The engine's Live editor: the whole file in one text view.
    case live
    /// The engine's block editor. Not offered: see `offered`.
    case blocks
    case source

    /// The ones to switch between. The block editor is hidden, not gone: add it
    /// here to try it again.
    static let offered: [EditorMode] = [.live, .source]

    var id: Self { self }

    var title: String {
        switch self {
        case .live: return "Write"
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

/// One Markdown file, in the Live editor or as source.
///
/// The engine's `MarkdownDocumentModel` holds the text while the file is open;
/// the editors all work on that one model, so switching between them has no second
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
    #if os(iOS)
    @State private var isTyping = false
    @State private var hasKeyboardOnScreen = false
    #endif
    @State private var barHeight: CGFloat = 0

    @AppStorage(SourceEditorSettings.showsLineNumbersKey) private var showsLineNumbers = true
    @AppStorage(SourceEditorSettings.wrapsLinesKey) private var wrapsLines = true
    /// On top of the system's text size, for every view.
    @AppStorage(EditorSettings.textScaleKey) private var textScale = 1.0
    /// How much Markdown the Live editor shows around the cursor.
    @AppStorage(EditorSettings.liveRevealKey) private var liveReveal = LiveSyntaxReveal.block.rawValue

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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if floats { EditorBar(live: live, mode: shownMode) }
                }
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            }
            .environment(\.markdownFloatingBarHeight, barHeight)
            #if os(iOS)
            .background {
                TypingObserver(
                    mode: mode, live: live, source: source,
                    isTyping: $isTyping, hasKeyboardOnScreen: $hasKeyboardOnScreen
                )
            }
            #endif
            // In the block editor: the block being edited drawn styled, its
            // syntax hidden.
            .environment(\.markdownLiveEditing, true)
            .environment(\.markdownTextScale, textScale)
            .environment(\.markdownImageResolver, imageResolver)
            // For the Format and Insert menus in the menu bar (Mac, iPad).
            .focusedSceneObject(mode == .live ? live : nil)
            .toolbar { toolbar }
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

    /// The one text all of them write to.
    private var text: Binding<String> {
        Binding(
            get: { model.text },
            set: { _ = model.setText($0) }
        )
    }

    private var shownMode: Binding<EditorMode> {
        Binding(get: { mode }, set: { show($0) })
    }

    // MARK: - The bars
    //
    // On the Mac and on iPhone the switch is in `EditorBar`, over the file's
    // foot; on iPad in the navigation bar. The journal has an iPhone's in the
    // system's bar at the bottom, which a document's screen does not show.

    /// Whether the floating toolbar is there. Not on an iPhone that is being
    /// typed on: its keyboard has the formatting on it.
    private var floats: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact && !isTyping
        #else
        return true
        #endif
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        if horizontalSizeClass == .regular { wideControls } else { phoneControls }
        #endif
        ToolbarItem(placement: .primaryAction) { moreMenu }
    }

    #if os(iOS)
    /// In the navigation bar, in groups that are each a capsule of their own.
    @ToolbarContentBuilder
    private var wideControls: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if mode == .live, isTyping, hasKeyboardOnScreen {
                // The keyboard has the formatting on its bar, and no Cmd-Z.
                UndoButtons(live: live)
            } else {
                FormatMenu(live: live).disabled(mode != .live)
                InsertMenu(live: live).disabled(mode != .live)
            }
        }
        ToolbarGroupGap()
        ToolbarItem(placement: .primaryAction) { EditorModePicker(mode: shownMode) }
        ToolbarGroupGap()
    }

    /// While typing; `EditorBar` has the rest.
    @ToolbarContentBuilder
    private var phoneControls: some ToolbarContent {
        if isTyping {
            ToolbarItem(placement: .primaryAction) {
                if mode == .live {
                    UndoButton(live: live)
                } else {
                    Button(action: hideKeyboard) {
                        Label("Hide Keyboard", systemImage: "keyboard.chevron.compact.down")
                    }
                }
            }
            ToolbarGroupGap()
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    #endif

    private var moreMenu: some View {
        Menu {
            shareButton
            if mode == .live {
                Button { live.find() } label: { Label("Find\u{2026}", systemImage: "magnifyingglass") }
            }
            Divider()
            ViewOptions(mode: mode)
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .help("Share, find, text size and editor options")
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
