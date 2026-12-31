# Changelog

What a tester notices, newest build first. The text shown in TestFlight ("What
to Test") for each build is in `docs/testflight/<version>-<build>.txt`.

## 0.1 (2) -- 2026-12-31

iPhone and iPad. SwiftyMarkdownView 3.62.2.

### New

- One switch between **Write** and **Source**, as in Simple Markdown Journal: in
  the navigation bar on iPad, in a floating bar at the bottom on iPhone.
- A **More** menu for Share, Find, the text size, line numbers, line wrapping
  and how much Markdown is shown while writing.
- iPad: Format and Insert in the navigation bar; Undo and Redo take their place
  while the keyboard is on screen.
- iPhone: Insert in the floating bar, Undo at the top while typing.

### Changed

- The editor that was called Live is now called Write.
- The block editor is hidden.

### Fixed

- Switching from Write to Source after typing, deleting, pasting or undoing put
  the cursor where it had been before that last change.

## 0.1 (1) -- 2026-12-31

The first build in TestFlight, for iPhone and iPad. SwiftyMarkdownView 3.62.1.

- Opens, edits and creates Markdown files (`.md`, `.markdown`) where they are.
- Three editors for the same file: Live, Blocks and Source.
