# Mini Markdown Editor

A document app for iOS and macOS that opens one `.md` file at a time, as a
tester for [SwiftyMarkdownView](../SwiftyMarkdownView) without the journal
around it.

- **Live** (what a file opens in): the engine's `MarkdownLiveEditor`, one text
  view for the whole file, with its Format and Insert menus.
- **Blocks**: the engine's `MarkdownEditorView` with formatted editing on and
  `MarkdownToolbar`.
- **Source**: the journal's `SourceEditorView` -- Runestone with tree-sitter
  Markdown highlighting on iPhone and iPad, a plain monospaced text view on the
  Mac (Runestone is UIKit only). The journal's file plus a text size.

The toolbar menu switches between them, carrying the caret or the scroll
position across.

The engine is a path dependency on `../SwiftyMarkdownView`, so engine changes
show up on the next build without committing or tagging.

## Building

```sh
brew install xcodegen
xcodegen generate && open MiniMarkdownEditor.xcodeproj
```

Schemes: `Mini Markdown Editor (iOS)` and `Mini Markdown Editor (macOS)`.
`Samples/Showcase.md` covers most of what the engine renders.
