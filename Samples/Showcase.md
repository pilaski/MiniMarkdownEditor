# Mini Markdown Editor

A tester for **SwiftyMarkdownView**: open any `.md` file and look at it in
*Read*, *Edit*, *Select* and *Source*.

## Inline

**Bold**, *italic*, ~~strikethrough~~, `code`, ==highlight==, a
[link](https://example.com) and a #hashtag.

## Lists

- One
- Two
  - Nested
    - Deeper
- [ ] An open task
- [x] A done task

1. First
2. Second
3. Third

> A block quote,
> over two lines.

## Code

```swift
let model = MarkdownDocumentModel("# Hello")
```

## Table

| Name | Value |
| :--- | ----: |
| one  |     1 |
| two  |     2 |

## Diagram

```mermaid
graph LR
  A[Source] --> B[Engine] --> C[View]
```

---

The end.
