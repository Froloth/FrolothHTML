# OozooHTML

A pure Swift HTML5 parser, CSS selector engine, Readability article extractor, and HTML-to-Markdown converter built on Foundation only (no WebKit, libxml2, or JavaScript runtime).

It implements a WHATWG tokenizer and tree builder (`HTMLParser`), DOM traversal and CSS selectors (`querySelector` / `querySelectorAll`), a port of Mozilla Readability 0.6.0 (`Readability`), and a Turndown 7.2.5 + GFM converter (`HTMLMarkdownConverter`). Targets iOS 16+ and macOS 13+ with Swift 6.2. The test suite has 40 tests covering the 128-page Mozilla Readability corpus, html5lib tokenizer fixtures, and WPT tree-construction fixtures.

## Installation

Add `OozooHTML` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/oozoofrog/OozooHTML.git", from: "0.1.0")
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [
            .product(name: "OozooHTML", package: "OozooHTML")
        ]
    )
]
```

## Quick Start

```swift
import Foundation
import OozooHTML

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

> **Note**: `Readability.parse(_:url:options:)` mutates the passed `HTMLNode` document tree (matching `Readability.js`). For preprocessed HTML with math or footnote annotations, pass the same `notationAttribute` during normalization and conversion (default: `data-oozoo-math-notation`).

## Testing

Run the test suite with Swift 6.2 or later:

```sh
swift test
```

## Related

- [OozooMarkdown](https://github.com/oozoofrog/OozooMarkdown): Modular Swift libraries for GFM, LaTeX, code syntax, Mermaid, and document images.
- [OozooReader](https://github.com/oozoofrog/OozooReader): Read-only `WKWebView` and native TextKit 2 / CoreText readers built on `OozooMarkdown`.
- [Devlog: Building Ribbonpage in 12 Days](https://oozoofrog.dev/blog/ribbonpage-12-day-devlog-en/)

## License

MIT. See [LICENSE](LICENSE).

Ported upstream components carry their respective notices in [THIRD_PARTY.md](THIRD_PARTY.md) and `THIRD_PARTY_LICENSES/`:
- Mozilla Readability 0.6.0 (Apache-2.0)
- Turndown 7.2.5 and `turndown-plugin-gfm` 1.0.2 (MIT)
- WHATWG HTML named character references (CC BY 4.0)
