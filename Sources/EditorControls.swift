import SwiftUI
import MarkdownViewSwiftUI
import MarkdownLiveEditor

// The bars around a file, as the journal has them around a note
// (`NoteControls.swift`), without its reader and what stands for saving there.

/// Live or Source, in an iPad's navigation bar.
struct EditorModePicker: View {
    @Binding var mode: EditorMode

    var body: some View {
        Picker("View", selection: $mode) {
            ForEach(EditorMode.offered) { mode in
                Image(systemName: mode.symbol)
                    .accessibilityLabel(mode.title)
                    .tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .help("Write, or see the file as it is stored")
    }
}

/// The floating toolbar over a file's foot, on the Mac and iPhone: what can be
/// done where the caret is, dimmed over the source, and the switch. An iPhone
/// has room for the Insert menu only.
struct EditorBar: View {
    @ObservedObject var live: LiveEditorHandle
    @Binding var mode: EditorMode

    var body: some View {
        MarkdownToolbarPill {
            Group {
                #if os(iOS)
                MarkdownInsertButton(live.commands)
                #else
                MarkdownFormattingButtons(live.commands)
                #endif
            }
            .disabled(mode != .live)
        } trailing: {
            MarkdownToolbarSwitch(
                selection: $mode,
                choices: EditorMode.offered.map { .init($0, title: $0.title, systemImage: $0.symbol) }
            )
        }
    }
}

/// How the text looks where the caret is.
struct FormatMenu: View {
    let live: LiveEditorHandle

    var body: some View {
        Menu {
            LiveMenuItems(.format, handle: live)
        } label: {
            Label("Format", systemImage: "textformat")
        }
        .help("Format the text where the cursor is")
    }
}

/// What can be put into the file where the caret is.
struct InsertMenu: View {
    let live: LiveEditorHandle

    var body: some View {
        Menu {
            LiveMenuItems(.insert, handle: live)
        } label: {
            Label("Insert", systemImage: "plus")
        }
        .help("Insert where the cursor is")
    }
}

/// Undo and Redo, in an iPad's toolbar while its keyboard is on screen.
struct UndoButtons: View {
    @ObservedObject var live: LiveEditorHandle

    var body: some View {
        Button { live.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
            .disabled(!live.canUndo)
        Button { live.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
            .disabled(!live.canRedo)
    }
}

/// Undo, with Redo behind a long press: one button in an iPhone's navigation
/// bar while the keyboard is up.
struct UndoButton: View {
    @ObservedObject var live: LiveEditorHandle

    var body: some View {
        Menu {
            UndoButtons(live: live)
        } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
        } primaryAction: {
            live.undo()
        }
        .disabled(!live.canUndo && !live.canRedo)
    }
}

/// The gap between two groups of toolbar buttons, so each group is a capsule
/// of its own. Nothing before iOS 26 and macOS 26, where buttons are not drawn
/// in capsules and the toolbar spaces them already.
struct ToolbarGroupGap: ToolbarContent {
    var placement: ToolbarItemPlacement = .primaryAction

    var body: some ToolbarContent {
        if #available(iOS 26, macOS 26, *) {
            ToolbarSpacer(.fixed, placement: placement)
        }
    }
}

#if os(iOS)
/// Tells whether the file is being typed in, and whether that is on a keyboard
/// on screen. A view of its own, so that the file is drawn again when that
/// changes and not on every keystroke, which is what the handles report.
struct TypingObserver: View {
    let mode: EditorMode
    @ObservedObject var live: LiveEditorHandle
    @ObservedObject var source: SourceEditorHandle
    @Binding var isTyping: Bool
    @Binding var hasKeyboardOnScreen: Bool

    var body: some View {
        Color.clear
            .onChange(of: value, initial: true) { isTyping = value }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let screen = (note.object as? UIScreen ?? .main).bounds
                // With a keyboard of keys only its bar is there, or nothing.
                hasKeyboardOnScreen = frame.width >= screen.width && screen.maxY - frame.minY > 150
            }
    }

    private var value: Bool {
        switch mode {
        case .live: return live.isEditing
        case .source: return source.isEditing
        case .blocks: return false
        }
    }
}
#endif

/// The text size and the switches of whichever editor is shown, in the More
/// menu.
struct ViewOptions: View {
    let mode: EditorMode

    @AppStorage(SourceEditorSettings.showsLineNumbersKey) private var showsLineNumbers = true
    @AppStorage(SourceEditorSettings.wrapsLinesKey) private var wrapsLines = true
    @AppStorage(EditorSettings.textScaleKey) private var textScale = 1.0
    @AppStorage(EditorSettings.liveRevealKey) private var liveReveal = LiveSyntaxReveal.block.rawValue

    private static let scales = [0.7, 0.8, 0.9, 1.0, 1.1, 1.25, 1.4, 1.6, 1.8, 2.0]

    var body: some View {
        ControlGroup {
            Button { step(-1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                .disabled(textScale <= Self.scales.first!)
            Button("\(Int((textScale * 100).rounded())) %") { textScale = 1 }
                .accessibilityLabel("Actual Size")
            Button { step(1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                .disabled(textScale >= Self.scales.last!)
        }
        #if os(iOS)
        // More than one step at a time.
        .menuActionDismissBehavior(.disabled)
        #endif
        if mode == .source {
            #if os(iOS)
            // Runestone's gutter; the Mac's plain text view has none to show.
            Toggle(isOn: $showsLineNumbers) { Label("Line Numbers", systemImage: "list.number") }
            #endif
            Toggle(isOn: $wrapsLines) { Label("Wrap Lines", systemImage: "arrow.turn.down.left") }
        } else {
            Picker(selection: $liveReveal) {
                Text("Whole Paragraph").tag(LiveSyntaxReveal.block.rawValue)
                Text("At the Cursor").tag(LiveSyntaxReveal.caret.rawValue)
            } label: {
                Label("Show Markdown", systemImage: "number")
            }
            .pickerStyle(.menu)
        }
    }

    /// To the next size in the list, from wherever the current one is.
    private func step(_ direction: Int) {
        let next = direction > 0
            ? Self.scales.first { $0 > textScale + 0.001 }
            : Self.scales.last { $0 < textScale - 0.001 }
        if let next { textScale = next }
    }
}

/// Under which names the editors' options are remembered, beside
/// `SourceEditorSettings`.
enum EditorSettings {
    /// On top of the system's text size, for every view.
    static let textScaleKey = "textScale"
    /// How much Markdown the Live editor shows around the cursor.
    static let liveRevealKey = "live.reveal"
}
