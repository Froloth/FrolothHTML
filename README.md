# FrolothHTML

FrolothHTML is a pure Swift HTML5 parser, CSS selector engine, Readability article extractor, and HTML-to-Markdown converter built on Foundation without WebKit, libxml2, or a JavaScript runtime.

The library includes `HTMLParser` for WHATWG tokenization and tree construction, `querySelector` and `querySelectorAll` for DOM traversal and CSS selectors, `Readability` as a port of Mozilla Readability 0.6.0, and `HTMLMarkdownConverter` as a port of Turndown 7.2.5 with GFM support. It targets iOS 16+ and macOS 13+ with Swift 6.2. The test suite runs 40 tests across the 128-page Mozilla Readability corpus, html5lib tokenizer fixtures, and WPT tree-construction fixtures.

## Installation

Add `FrolothHTML` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Froloth/FrolothHTML.git", from: "0.2.0")
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [
            .product(name: "FrolothHTML", package: "FrolothHTML")
        ]
    )
]
```

## Quick start

```swift
import Foundation
import FrolothHTML

let html = "<html><body><article><h1>Hello</h1><p>Read <strong>world</strong>.</p></article></body></html>"
let document = HTMLParser.parse(html)

// Query with CSS selectors and convert to Markdown
if let node = try document.querySelector("article") {
    let markdown = HTMLMarkdownConverter.convert(node).markdown
}

// Or extract article content and metadata with Readability
if Readability.isProbablyReaderable(document),
   let article = try Readability.parse(document, url: URL(string: "https://example.com/post")) {
    let markdown = HTMLMarkdownConverter.convert(article.content).markdown
}
```

`Readability.parse(_:url:options:)` mutates the passed `HTMLNode` document tree to match `Readability.js`. For preprocessed HTML with math or footnote annotations, pass the same `notationAttribute` during normalization and conversion. The default attribute name is `data-froloth-math-notation`.

## Testing

Run the test suite with Swift 6.2 or later:

```sh
swift test
```

## Related

- [FrolothMarkdown](https://github.com/Froloth/FrolothMarkdown) provides Swift libraries for GFM, LaTeX, code syntax, Mermaid, and document images.
- [FrolothReader](https://github.com/Froloth/FrolothReader) provides read-only `WKWebView` and native TextKit 2 and CoreText readers built on `FrolothMarkdown`.
- [Devlog: Building Ribbonpage in 12 Days](https://oozoofrog.dev/blog/ribbonpage-12-day-devlog-en/)

## License

MIT. See [LICENSE](LICENSE).

Ported upstream components carry their notices in [THIRD_PARTY.md](THIRD_PARTY.md) and `THIRD_PARTY_LICENSES/`:
- Mozilla Readability 0.6.0, Apache-2.0
- Turndown 7.2.5 and `turndown-plugin-gfm` 1.0.2, MIT
- WHATWG HTML named character references, CC BY 4.0
