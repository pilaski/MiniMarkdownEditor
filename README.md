# Mini Markdown Editor

A document app for iOS and macOS that opens one `.md` file at a time, as a
tester for [SwiftyMarkdownView](../SwiftyMarkdownView) without the journal
around it.

- **Write** (what a file opens in): the engine's `MarkdownLiveEditor`, one text
  view for the whole file, with its Format and Insert menus.
- **Source**: the journal's `SourceEditorView` -- Runestone with tree-sitter
  Markdown highlighting on iPhone and iPad, a plain monospaced text view on the
  Mac (Runestone is UIKit only). The journal's file plus a text size.

The switch between them is the journal's without its reader: in the navigation
bar on iPad, in the floating toolbar on iPhone and the Mac. It carries the caret
or the scroll position across. Share, Find, the text size and the editors'
options are in the More menu.

The engine's block editor (`MarkdownEditorView`) is still built in but hidden:
add `.blocks` to `EditorMode.offered` to switch to it.

The engine is a path dependency on `../SwiftyMarkdownView`, so engine changes
show up on the next build without committing or tagging.

## Building

```sh
brew install xcodegen
xcodegen generate && open MiniMarkdownEditor.xcodeproj
```

Schemes: `Mini Markdown Editor (iOS)` and `Mini Markdown Editor (macOS)`.
`Samples/Showcase.md` covers most of what the engine renders.

## Releases

`CHANGELOG.md` has what changed in each build, `docs/testflight/` the text testers
see in TestFlight, one file per build.
