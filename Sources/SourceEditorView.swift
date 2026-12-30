#if canImport(SwiftUI)
import SwiftUI
import MarkdownViewSwiftUI

/// The text as it is written: every `#`, every `*`, every line.
///
/// Taken from SimpleMarkdownJournal (`JournalUI/Views/SourceEditorView.swift`)
/// as it is, so that what is tested here is what the journal ships.
///
/// Runestone on iPhone and iPad, where it gives syntax highlighting, line
/// numbers and a text view built for code. It is UIKit through and through and
/// has no Mac version, so the Mac gets a plain monospaced text view: the same
/// text, the same rule, less colour.
@MainActor
struct SourceEditorView: View {

    @Binding var text: String

    /// Where to put the caret on opening, as a UTF-16 range into `text`: where
    /// it was in the block editor, so switching views keeps your place.
    var initialSelection: NSRange?

    /// Whether lines are numbered in a gutter. iPhone and iPad only.
    var showsLineNumbers = true

    /// Whether a long line wraps to the width of the screen or runs on and
    /// scrolls sideways.
    var wrapsLines = true

    /// The text size, as a factor of the platform's usual one.
    var fontScale: CGFloat = 1

    /// Told where the caret is whenever it moves, as a UTF-16 range, so that
    /// switching back to the block editor can open the line that was being
    /// worked on here.
    var onSelectionChange: (NSRange) -> Void = { _ in }

    var body: some View {
        #if canImport(Runestone) && os(iOS)
        RunestoneSourceEditor(
            text: $text,
            initialSelection: initialSelection,
            showsLineNumbers: showsLineNumbers,
            wrapsLines: wrapsLines,
            fontScale: fontScale,
            onSelectionChange: onSelectionChange
        )
        .ignoresSafeArea(.container, edges: .bottom)
        #elseif os(macOS)
        PlainSourceEditor(
            text: $text,
            initialSelection: initialSelection,
            wrapsLines: wrapsLines,
            fontScale: fontScale,
            onSelectionChange: onSelectionChange
        )
        #else
        TextEditor(text: $text)
            .font(.system(.body, design: .monospaced))
        #endif
    }
}

/// The source editor's two switches, remembered across launches.
///
/// Settings rather than state, because they are about how somebody likes to
/// read source -- the same answer for every note -- and having to turn line
/// numbers off again every time a note opens would be a preference the app
/// keeps forgetting.
enum SourceEditorSettings {
    static let showsLineNumbersKey = "source.showsLineNumbers"
    static let wrapsLinesKey = "source.wrapsLines"
}

// MARK: - Offsets

/// Converting between the two ways the editors count.
///
/// The Markdown engine counts UTF-8 bytes; UIKit and AppKit text views count
/// UTF-16 units. An emoji is four of one and two of the other, so passing a
/// caret between the two without converting puts it in the wrong place -- or
/// in the middle of a character.
enum SourceOffsets {

    /// The UTF-16 offset of a UTF-8 offset into `text`, clamped to it.
    ///
    /// An offset inside a character rounds down to the character's start.
    static func utf16(fromUTF8 offset: Int, in text: String) -> Int {
        var utf8 = 0
        var utf16 = 0
        for scalar in text.unicodeScalars {
            let next = utf8 + UTF8.width(scalar)
            guard next <= offset else { break }
            utf8 = next
            utf16 += UTF16.width(scalar)
        }
        return utf16
    }

    /// The UTF-8 offset of a UTF-16 offset into `text`, clamped to it.
    ///
    /// Between the two halves of a surrogate pair rounds down, as above.
    static func utf8(fromUTF16 offset: Int, in text: String) -> Int {
        var utf8 = 0
        var utf16 = 0
        for scalar in text.unicodeScalars {
            let next = utf16 + UTF16.width(scalar)
            guard next <= offset else { break }
            utf16 = next
            utf8 += UTF8.width(scalar)
        }
        return utf8
    }
}

#if canImport(Runestone) && os(iOS)
import UIKit
import Runestone
import TreeSitterMarkdownRunestone
import TreeSitterMarkdownInlineRunestone

/// Runestone's text view, kept in step with a SwiftUI binding.
private struct RunestoneSourceEditor: UIViewRepresentable {

    @Binding var text: String
    var initialSelection: NSRange?
    var showsLineNumbers: Bool
    var wrapsLines: Bool
    var fontScale: CGFloat
    var onSelectionChange: (NSRange) -> Void

    func makeUIView(context: Context) -> TextView {
        let view = TextView()
        view.editorDelegate = context.coordinator
        view.backgroundColor = .systemBackground
        view.showLineNumbers = showsLineNumbers
        view.lineSelectionDisplayType = .line
        view.isLineWrappingEnabled = wrapsLines
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: 12, right: 12)
        view.setState(Self.state(for: text, scale: fontScale, provider: context.coordinator.languages))
        context.coordinator.lastPushed = text
        context.coordinator.fontScale = fontScale
        context.coordinator.watchTheApp(for: view)
        context.coordinator.autoscroller = SourceAutoscroller(textView: view)

        if let initialSelection {
            // After the layout pass, or the scroll has nothing to scroll to.
            DispatchQueue.main.async {
                let length = (view.text as NSString).length
                let location = min(initialSelection.location, length)
                let range = NSRange(
                    location: location,
                    length: min(initialSelection.length, length - location)
                )
                view.selectedRange = range
                view.scrollRangeToVisible(range)
                view.becomeFirstResponder()
            }
        }
        return view
    }

    func updateUIView(_ view: TextView, context: Context) {
        context.coordinator.parent = self
        if view.showLineNumbers != showsLineNumbers { view.showLineNumbers = showsLineNumbers }
        if view.isLineWrappingEnabled != wrapsLines { view.isLineWrappingEnabled = wrapsLines }
        if context.coordinator.fontScale != fontScale {
            context.coordinator.fontScale = fontScale
            view.theme = MarkdownSourceTheme(scale: fontScale)
        }

        // Only when the text changed from *outside* -- the file reverted,
        // the document's own undo. Pushing back what the view
        // itself just reported would reset the state on every keystroke, which
        // is the caret jumping to the start and the undo stack emptying.
        guard text != context.coordinator.lastPushed, text != view.text else { return }
        view.setState(Self.state(for: text, scale: fontScale, provider: context.coordinator.languages))
        context.coordinator.lastPushed = text
    }

    static func dismantleUIView(_ view: TextView, coordinator: Coordinator) {
        coordinator.stopWatchingTheApp()
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    private static func state(
        for text: String, scale: CGFloat, provider: TreeSitterLanguageProvider
    ) -> TextViewState {
        TextViewState(
            text: text,
            theme: MarkdownSourceTheme(scale: scale),
            language: .markdown,
            languageProvider: provider
        )
    }

    @MainActor
    final class Coordinator: NSObject, TextViewDelegate {
        var parent: RunestoneSourceEditor
        var lastPushed = ""
        var fontScale: CGFloat = 1
        let languages = InlineMarkdownProvider()

        /// The view, while the app is away, if it had the keyboard when it
        /// left -- so it can be given it back.
        private weak var resigned: TextView?
        /// The view `watchTheApp(for:)` looks after. Held here rather than
        /// captured by the observer, which Xcode 27's region checker refuses
        /// to send into a main-actor closure.
        private weak var watched: TextView?
        private var observers: [NSObjectProtocol] = []

        /// Scrolls while a caret or a selection is dragged to an edge.
        var autoscroller: SourceAutoscroller?

        init(parent: RunestoneSourceEditor) { self.parent = parent }

        nonisolated func textViewDidChange(_ textView: TextView) {
            MainActor.assumeIsolated {
                let text = textView.text
                lastPushed = text
                parent.text = text
            }
        }

        nonisolated func textViewDidChangeSelection(_ textView: TextView) {
            MainActor.assumeIsolated {
                // Only a caret somebody is using. Loading the text moves the
                // selection too, to the top, and reporting that would make a
                // glance at the source and back open the first block as
                // though it had been chosen.
                guard textView.isFirstResponder else { return }
                parent.onSelectionChange(textView.selectedRange)
            }
        }

        /// Takes the keyboard away from the text view while the app is not
        /// active, and gives it back when it is.
        ///
        /// This is the crash on locking the phone in Source. As the app
        /// resigns active, UIKit's text system asks the focused text input to
        /// compare positions it has not made itself -- placeholders it uses
        /// while it tears down the keyboard and takes the app's snapshot.
        /// Runestone's `compare(_:to:)` expects only its own positions and
        /// stops the process on anything else (it already allows for this on
        /// Mac Catalyst, and nowhere else). A text view that is not first
        /// responder is never asked, so it is simply not first responder while
        /// the app is away.
        func watchTheApp(for view: TextView) {
            watched = view
            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let view = self.watched, view.isFirstResponder else { return }
                    self.resigned = view
                    view.resignFirstResponder()
                }
            })
            observers.append(center.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let view = self.resigned else { return }
                    self.resigned = nil
                    if view.window != nil { view.becomeFirstResponder() }
                }
            })
        }

        func stopWatchingTheApp() {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers = []
        }
    }

    /// The inline grammar, for what the block grammar hands on.
    ///
    /// Markdown is two tree-sitter grammars: one for blocks, which marks each
    /// paragraph's inline content as `markdown_inline` for another grammar to
    /// read. Without this, headings and lists would be highlighted and every
    /// `*emphasis*` and `[link](…)` inside them would not.
    ///
    /// Asked from Runestone's parsing queue, not the main thread, so it holds
    /// nothing but a language built once.
    final class InlineMarkdownProvider: TreeSitterLanguageProvider, @unchecked Sendable {
        private let inline = TreeSitterLanguage.markdownInline

        func treeSitterLanguage(named languageName: String) -> TreeSitterLanguage? {
            languageName == "markdown_inline" ? inline : nil
        }
    }
}

/// Scrolls the source while the caret or a selection's end is held near the
/// top or bottom edge, and carries the caret or that end along.
///
/// The system does this for its own text views and for nothing else:
/// Runestone draws its own text, and dragging a selection to the edge of it
/// simply stopped there, the loupe sliding under the toolbar with nothing
/// scrolling (build 84). So this watches the touches -- without taking any --
/// and does what UIKit's autoscroll would: while a finger that is choosing
/// text rather than scrolling stays in the band along an edge, the view moves
/// a little each frame, faster nearer the edge, and the caret or the moving
/// end follows the finger to wherever the text under it now is.
@MainActor
final class SourceAutoscroller: NSObject, UIGestureRecognizerDelegate {
    private weak var textView: TextView?
    private let watcher = UILongPressGestureRecognizer()
    private var link: CADisplayLink?
    /// The finger, in the view's visible coordinates (not the content's).
    private var finger: CGPoint?
    private var began = Date()
    /// The selection when the touch began: only a touch that has moved the
    /// caret or a selection is choosing text.
    private var selectionAtStart: NSRange?

    /// How deep the band along each edge is, and the most a frame scrolls.
    private let band: CGFloat = 44
    private let fastest: CGFloat = 16

    init(textView: TextView) {
        self.textView = textView
        super.init()
        watcher.minimumPressDuration = 0
        watcher.allowableMovement = .greatestFiniteMagnitude
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesBegan = false
        watcher.delaysTouchesEnded = false
        watcher.delegate = self
        watcher.addTarget(self, action: #selector(touched(_:)))
        textView.addGestureRecognizer(watcher)
    }

    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }

    @objc private func touched(_ recognizer: UILongPressGestureRecognizer) {
        guard let textView else { return stop() }
        switch recognizer.state {
        case .began:
            began = Date()
            finger = nil
            selectionAtStart = textView.selectedRange
        case .changed:
            // A finger moving the page is scrolling, not choosing text.
            let pan = textView.panGestureRecognizer.state
            guard pan != .began, pan != .changed,
                  // A tap that happens to land near an edge is not a drag, and
                  // a finger resting there is not choosing anything until a
                  // text gesture has it: the page's pan gives way (fails) to a
                  // handle being dragged or the caret's loupe, or the caret has
                  // moved under it. Not the selection alone: Runestone sets it
                  // only once a handle is let go.
                  Date().timeIntervalSince(began) > 0.3,
                  pan == .failed || textView.selectedRange != selectionAtStart || link != nil
            else { return stop() }
            let point = recognizer.location(in: textView)
            finger = CGPoint(x: point.x, y: point.y - textView.contentOffset.y)
            if speed() == 0 { stopLink() } else { startLink() }
        default:
            stop()
        }
    }

    /// Points to scroll this frame: negative up, positive down, zero where
    /// the finger is not in either band.
    private func speed() -> CGFloat {
        guard let textView, let finger else { return 0 }
        let top = textView.adjustedContentInset.top
        let bottom = textView.bounds.height - textView.adjustedContentInset.bottom
        if finger.y < top + band {
            return -fastest * min(1, max(0.15, (top + band - finger.y) / band))
        }
        if finger.y > bottom - band {
            return fastest * min(1, max(0.15, (finger.y - (bottom - band)) / band))
        }
        return 0
    }

    private func startLink() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private func stop() {
        stopLink()
        finger = nil
    }

    @objc private func tick() {
        guard let textView, let finger else { return stop() }
        let step = speed()
        guard step != 0 else { return stopLink() }
        let top = -textView.adjustedContentInset.top
        let bottom = max(top, textView.contentSize.height + textView.adjustedContentInset.bottom - textView.bounds.height)
        let y = min(max(textView.contentOffset.y + step, top), bottom)
        guard y != textView.contentOffset.y else { return }
        textView.contentOffset.y = y
        follow(finger)
    }

    /// Puts the caret, or the end of the selection nearer the finger, under
    /// the finger.
    private func follow(_ finger: CGPoint) {
        guard let textView,
              let input = textView.subviews.first(where: { $0 is UITextInput }),
              let selection = textView.selectedTextRange
        else { return }
        let point = textView.convert(CGPoint(x: finger.x, y: finger.y + textView.contentOffset.y), to: input)
        guard let position = textView.closestPosition(to: point) else { return }
        if selection.isEmpty {
            textView.selectedTextRange = textView.textRange(from: position, to: position)
            return
        }
        // The end that moves is the one nearer the finger; the other stays.
        let startY = textView.caretRect(for: selection.start).midY - textView.contentOffset.y
        let endY = textView.caretRect(for: selection.end).midY - textView.contentOffset.y
        let fixed = abs(startY - finger.y) < abs(endY - finger.y) ? selection.end : selection.start
        let range = textView.compare(position, to: fixed) == .orderedAscending
            ? textView.textRange(from: position, to: fixed)
            : textView.textRange(from: fixed, to: position)
        if let range { textView.selectedTextRange = range }
    }
}

/// Colours for Markdown source, in the system's own palette.
///
/// Runestone's default theme is written for programming languages: it colours
/// `keyword`, `string`, `function` and the like, and passes over every name it
/// does not know. The Markdown grammars name what they find differently --
/// `text.title`, `text.emphasis`, `text.uri` -- so with the default theme a
/// Markdown file came out in one colour throughout. This one knows those names.
///
/// The marks are quiet and the words are not: a heading is bold in the text
/// colour, its `#` is in the accent colour; emphasis is italic, its `*` is
/// grey. What the file *says* stays as readable as the rendered note, and the
/// syntax is there to be seen without being what you read.
///
/// The current line is washed with the accent colour exactly as the block
/// being edited is in the block editor -- `MarkdownEditingHighlight` -- so
/// "where you are" looks the same in both.
final class MarkdownSourceTheme: Runestone.Theme, @unchecked Sendable {

    let font: UIFont
    let textColor: UIColor = .label

    init(scale: CGFloat = 1) {
        font = .monospacedSystemFont(ofSize: 15 * scale, weight: .regular)
    }

    let gutterBackgroundColor: UIColor = .systemBackground
    let gutterHairlineColor: UIColor = .separator
    let lineNumberColor: UIColor = .tertiaryLabel
    let lineNumberFont: UIFont = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    let selectedLineBackgroundColor = MarkdownSourceTheme.currentLine
    let selectedLinesLineNumberColor: UIColor = .secondaryLabel
    let selectedLinesGutterBackgroundColor = MarkdownSourceTheme.currentLine

    let invisibleCharactersColor: UIColor = .tertiaryLabel
    let pageGuideHairlineColor: UIColor = .separator
    let pageGuideBackgroundColor: UIColor = .secondarySystemBackground
    let markedTextBackgroundColor: UIColor = .systemYellow.withAlphaComponent(0.25)

    /// The accent colour at the block editor's strength, resolved for light
    /// and dark as they come.
    static var currentLine: UIColor {
        UIColor { traits in
            UIColor.tintColor.resolvedColor(with: traits)
                .withAlphaComponent(MarkdownEditingHighlight.opacity)
        }
    }

    /// What the two Markdown grammars call the things they find. See
    /// `highlights.scm` in TreeSitterLanguages.
    private enum Capture: String {
        case title = "text.title"
        case emphasis = "text.emphasis"
        case strong = "text.strong"
        case literal = "text.literal"
        case uri = "text.uri"
        case reference = "text.reference"
        case marker = "punctuation.special"
        case delimiter = "punctuation.delimiter"
        case escape = "string.escape"

        /// The most specific name that is one of these: `text.title.1` is a
        /// title, as Runestone's own lookup reads names.
        init?(_ name: String) {
            var parts = name.split(separator: ".")
            while !parts.isEmpty {
                if let found = Capture(rawValue: parts.joined(separator: ".")) {
                    self = found
                    return
                }
                parts.removeLast()
            }
            return nil
        }
    }

    func textColor(for highlightName: String) -> UIColor? {
        switch Capture(highlightName) {
        case .title, .emphasis, .strong: return .label
        case .literal: return .systemPink
        case .uri: return .secondaryLabel
        case .reference: return .tintColor
        case .marker: return .tintColor
        case .delimiter: return .tertiaryLabel
        case .escape: return .systemOrange
        case nil: return nil
        }
    }

    func fontTraits(for highlightName: String) -> FontTraits {
        switch Capture(highlightName) {
        case .title, .strong: return .bold
        case .emphasis: return .italic
        default: return []
        }
    }
}
#endif

#if os(macOS)
import AppKit

/// A monospaced text view, for the Mac, where Runestone does not run.
private struct PlainSourceEditor: NSViewRepresentable {

    @Binding var text: String
    var initialSelection: NSRange?
    var wrapsLines: Bool
    var fontScale: CGFloat
    var onSelectionChange: (NSRange) -> Void

    private var font: NSFont {
        .monospacedSystemFont(ofSize: NSFont.systemFontSize * fontScale, weight: .regular)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.font = font
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = NSSize(width: 8, height: 12)
        view.string = text
        Self.apply(wrapping: wrapsLines, to: scroll, view)
        context.coordinator.lastPushed = text

        if let initialSelection {
            DispatchQueue.main.async {
                let length = (view.string as NSString).length
                let location = min(initialSelection.location, length)
                let range = NSRange(
                    location: location,
                    length: min(initialSelection.length, length - location)
                )
                view.setSelectedRange(range)
                view.scrollRangeToVisible(range)
                view.window?.makeFirstResponder(view)
            }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        Self.apply(wrapping: wrapsLines, to: scroll, view)
        if view.font != font { view.font = font }
        // The same rule as the iOS twin: only text that arrived from outside.
        guard text != context.coordinator.lastPushed, text != view.string else { return }
        view.string = text
        context.coordinator.lastPushed = text
    }

    /// Wrapping at the view's width, or one long line per line that scrolls
    /// sideways. AppKit has no switch for it: it is the container tracking the
    /// view's width, or not.
    private static func apply(wrapping: Bool, to scroll: NSScrollView, _ view: NSTextView) {
        guard let container = view.textContainer,
              container.widthTracksTextView != wrapping
        else { return }
        scroll.hasHorizontalScroller = !wrapping
        view.isHorizontallyResizable = !wrapping
        container.widthTracksTextView = wrapping
        container.containerSize = NSSize(
            width: wrapping ? scroll.contentSize.width : CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        if wrapping { view.frame.size.width = scroll.contentSize.width }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainSourceEditor
        var lastPushed = ""

        init(parent: PlainSourceEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            lastPushed = view.string
            parent.text = view.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            // As on iOS: only a caret somebody is using.
            guard let view = notification.object as? NSTextView,
                  view.window?.firstResponder === view
            else { return }
            parent.onSelectionChange(view.selectedRange())
        }
    }
}
#endif
#endif
