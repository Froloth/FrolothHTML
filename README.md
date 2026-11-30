# OozooHTML

A Foundation-based HTML parser, DOM, article extractor, and HTML-to-Markdown converter for iOS 16 and macOS 13 or later. The library has no external dependencies.

```swift
import OozooHTML

let document = HTMLParser.parse("<article><p>Hello <strong>world</strong></p></article>")
let article = try document.querySelector("article")
let markdown = article.map { HTMLMarkdownConverter.convert($0).markdown }
// "Hello **world**"
```

Use `Readability.parse(_:url:)` to extract article content and metadata. For preprocessed HTML, pass the same `notationAttribute` during normalization and conversion. The default is `data-oozoo-math-notation`.

Run `swift test` from this directory with Swift 6.2 or later. See [THIRD_PARTY.md](THIRD_PARTY.md) for ported code, entity data, and test fixtures.
