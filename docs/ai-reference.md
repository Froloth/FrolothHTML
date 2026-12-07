# FrolothHTML AI Reference

Pure Swift HTML5 parser, CSS selector engine, Readability article extractor, and HTML-to-Markdown converter built solely on Foundation. No WebKit, libxml2, or JavaScript runtime dependencies.

- Swift tools version: `6.2`
- Platforms: `.iOS(.v16)`, `.macOS(.v13)`
- Product / module name: `FrolothHTML`

## Installation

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

## Concurrency Boundaries

| Type | Sendability | Notes |
| --- | --- | --- |
| `HTMLNode` | Non-`Sendable` (`final class`) | Mutable DOM reference tree. Keep parsing, querying, normalization, and Readability on one actor/task. |
| `ReadabilityArticle` | Non-`Sendable` (`struct`) | Holds `content: HTMLNode`. Convert to Markdown or extract `textContent`/`innerHTML` before crossing isolation boundaries. |
| `HTMLTokenizer` | Non-`Sendable` (`struct`) | Stateful mutating tokenizer; consume locally on one task. |
| `HTMLParseOptions`, `HTMLDocumentMode`, `HTMLFragmentContext` | `Sendable`, `Equatable` | Safe to pass across concurrency boundaries. |
| `HTMLNamespace`, `HTMLAttributeNamespace`, `HTMLAttribute`, `HTMLNode.Kind` | `Sendable`, `Equatable` | Value types safe across concurrency boundaries. |
| `HTMLTokenizerState`, `HTMLTokenAttribute`, `HTMLToken` | `Sendable`, `Equatable` | Token values safe across concurrency boundaries. |
| `ReadabilityOptions` | `Sendable`, `Equatable` | Safe to share across tasks. |
| `HTMLMarkdownResult` | `Sendable`, `Equatable` | Contains `markdown: String` and `imageURLs: [String: String]`. |
| `WebURL` | `Sendable` | WHATWG `http`/`https` URL value type. |
| `HTMLSelectorError`, `ReadabilityError` | `Error`, `Equatable` | Conforms to `Sendable` via `Error`. |

## Core Public API

### HTML Parsing (`HTMLParser.swift`)

```swift
public struct HTMLParseOptions: Sendable, Equatable {
    public var scripting: Bool                // default: false (parses <noscript> as markup)
    public var documentMode: HTMLDocumentMode? // default: nil (defaults to .quirks if no DOCTYPE)
    public init(scripting: Bool = false, documentMode: HTMLDocumentMode? = nil)
}

public enum HTMLDocumentMode: Sendable, Equatable {
    case quirks
    case limitedQuirks
    case noQuirks
}

public struct HTMLFragmentContext: Sendable, Equatable {
    public var namespace: HTMLNamespace       // default: .html
    public var localName: String
    public init(namespace: HTMLNamespace = .html, localName: String)
}

public enum HTMLParser {
    public static func parse(_ html: String, options: HTMLParseOptions = HTMLParseOptions()) -> HTMLNode
    public static func parseFragment(
        _ html: String,
        context: HTMLFragmentContext,
        options: HTMLParseOptions = HTMLParseOptions()
    ) -> [HTMLNode]
}
```

Notes:
- `HTMLParser.parse(_:options:)` keeps `<script>` elements in the tree per WHATWG HTML. Call `document.removeScriptingContent(inDocumentMarkup:)` if WebKit-style script stripping is needed.
- A DOCTYPE present in the HTML always overrides `options.documentMode`. Set `documentMode: .noQuirks` when parsing `outerHTML` captured from a rendered standards-mode page without its DOCTYPE.

### Direct Tokenization (`HTMLTokenizer.swift`)

```swift
public enum HTMLTokenizerState: Sendable, Equatable {
    case data, plaintext, rcdata, rawtext, scriptData, cdataSection
}

public struct HTMLTokenAttribute: Sendable, Equatable {
    public var name: String
    public var value: String
    public init(name: String, value: String)
}

public enum HTMLToken: Sendable, Equatable {
    case doctype(name: String?, publicID: String?, systemID: String?, forceQuirks: Bool)
    case startTag(name: String, attributes: [HTMLTokenAttribute], selfClosing: Bool)
    case endTag(name: String)
    case comment(String)
    case character(String)
}

public struct HTMLTokenizer {
    public init(_ input: String, state: HTMLTokenizerState = .data, lastStartTag: String? = nil)
    public mutating func nextToken() -> HTMLToken?
}
```

### DOM Tree & Serialization (`HTMLNode.swift`, `HTMLNode+DOM.swift`, `HTMLSerializer.swift`, `HTMLScriptingContent.swift`)

```swift
public enum HTMLNamespace: Sendable, Equatable { case html, svg, mathML }
public enum HTMLAttributeNamespace: String, Sendable, Equatable { case xlink, xml, xmlns }

public struct HTMLAttribute: Sendable, Equatable {
    public var namespace: HTMLAttributeNamespace?
    public var name: String
    public var value: String
    public init(namespace: HTMLAttributeNamespace? = nil, name: String, value: String)
}

public final class HTMLNode {
    public enum Kind: Sendable, Equatable {
        case document
        case documentFragment
        case documentType(name: String, publicID: String, systemID: String)
        case element
        case text
        case comment
    }

    public let kind: Kind
    public internal(set) var namespace: HTMLNamespace
    public internal(set) var localName: String
    public internal(set) var attributes: [HTMLAttribute]
    public internal(set) var data: String
    public internal(set) weak var parent: HTMLNode?
    public internal(set) var children: [HTMLNode]
    public internal(set) var templateContent: HTMLNode?

    // Creation
    public static func makeElement(_ name: String, attributes: [HTMLAttribute] = []) -> HTMLNode
    public static func makeText(_ data: String) -> HTMLNode
    public static func makeFragment() -> HTMLNode

    // Inspection & attributes
    public var isElement: Bool
    public func attribute(_ name: String) -> String?
    public func hasAttribute(_ name: String) -> Bool
    public func setAttribute(_ name: String, _ value: String)
    public func removeAttribute(_ name: String)
    public var classTokens: [String]
    public func hasClass(_ name: String) -> Bool
    public func isNamed(_ name: String) -> Bool

    // Navigation & text
    public var elementChildren: [HTMLNode]
    public var documentElement: HTMLNode?
    public var headElement: HTMLNode?
    public var bodyElement: HTMLNode?
    public var documentTitle: String
    public var previousSibling: HTMLNode?
    public var nextSibling: HTMLNode?
    public var nextElementSibling: HTMLNode?
    public var parentElement: HTMLNode?
    public var descendants: [HTMLNode]
    public func descendantElements() -> [HTMLNode]
    public var textContent: String
    public var textContentLength: Int // UTF-16 code units

    // Tree mutation & cloning
    public func append(_ node: HTMLNode)
    public func append(contentsOf nodes: [HTMLNode])
    public func prepend(_ node: HTMLNode)
    public func replaceChildren(with nodes: [HTMLNode])
    public func replaceWith(_ nodes: [HTMLNode])
    public func replaceWith(_ node: HTMLNode)
    public func remove()
    public func deepCopy() -> HTMLNode
    public func shallowCopy() -> HTMLNode

    // Serialization & script sanitization
    public var innerHTML: String
    public var outerHTML: String
    public func removeScriptingContent(inDocumentMarkup: Bool = false)
}
```

Notes:
- HTML `<template>` elements store their contents in `templateContent` (a `.documentFragment`), not `children`. Traversal (`descendants`, `descendantElements()`, `textContent`, CSS selector queries) does not enter `templateContent`; `deepCopy()`, `innerHTML`, `outerHTML`, and `removeScriptingContent` do.
- `removeScriptingContent(inDocumentMarkup:)` removes non-MathML `<script>` elements, `on*` event handler attributes, and `javascript:` URLs in URL attributes.

### CSS Selectors (`HTMLSelector.swift`)

```swift
public enum HTMLSelectorError: Error, Equatable {
    case unsupported(String)
    case invalid(String)
}

public extension HTMLNode {
    func querySelectorAll(_ selector: String) throws -> [HTMLNode]
    func querySelector(_ selector: String) throws -> HTMLNode?
    func matches(_ selector: String) throws -> Bool
    func closest(_ selector: String) throws -> HTMLNode?
}
```

Supported selector grammar (exact subset):
- Comma-separated selector lists
- Combinators: descendant (whitespace), `>`, `+`, `~`
- Type selectors (ASCII case-insensitive for HTML elements) and `*`
- `#id` and `.class`
- Attribute selectors: `[a]`, `[a=v]`, `[a~=v]`, `[a^=v]`, `[a$=v]`, `[a*=v]` (quoted or bare values)
- Pseudo-classes: `:is(<selector list>)`, `:has(<relative selector list>)`, `:nth-child(An+B)` (including `odd` and `even`), `:scope`

Any other pseudo-class (for example `:not(...)`, `:first-child`), any pseudo-element (`::before`), namespace prefix, or attribute case flag throws `HTMLSelectorError.unsupported`. Malformed syntax throws `HTMLSelectorError.invalid`.

### Readability Article Extraction (`Article/Readability.swift`)

Swift port of Mozilla Readability 0.6.0.

```swift
public struct ReadabilityOptions: Sendable, Equatable {
    public var maxElemsToParse: Int       // default: 0 (no limit)
    public var nbTopCandidates: Int       // default: 5
    public var charThreshold: Int         // default: 500
    public var classesToPreserve: [String] // default: []
    public var keepClasses: Bool          // default: false
    public var disableJSONLD: Bool        // default: false
    public var linkDensityModifier: Double // default: 0
    public init(
        maxElemsToParse: Int = 0,
        nbTopCandidates: Int = 5,
        charThreshold: Int = 500,
        classesToPreserve: [String] = [],
        keepClasses: Bool = false,
        disableJSONLD: Bool = false,
        linkDensityModifier: Double = 0
    )
}

public struct ReadabilityArticle {
    public var title: String
    public var byline: String?
    public var dir: String?
    public var lang: String?
    public var content: HTMLNode          // detached <div id="readability-page-1" class="page">
    public var textContent: String
    public var length: Int                // UTF-16 code units
    public var excerpt: String?
    public var siteName: String?
    public var publishedTime: String?
}

public enum ReadabilityError: Error, Equatable {
    case tooManyElements(Int)
}

public enum Readability {
    public static func parse(
        _ document: HTMLNode,
        url: URL?,
        options: ReadabilityOptions = ReadabilityOptions()
    ) throws(ReadabilityError) -> ReadabilityArticle?

    public static func isProbablyReaderable(
        _ document: HTMLNode,
        minContentLength: Int = 140,
        minScore: Double = 20
    ) -> Bool
}
```

Mutation semantics:
- `Readability.isProbablyReaderable(_:minContentLength:minScore:)` does **not** mutate `document`.
- `Readability.parse(_:url:options:)` **mutates `document` in place** (matching `Readability.js`). If you need the original DOM afterward, call `document.deepCopy()` before parsing or re-parse the HTML string.
- Pass `url` to resolve relative links/images (also respecting `<base href>`). Passing `nil` leaves relative URLs unchanged.

### Article Preprocessing (`Article/ArticleNormalization.swift`)

```swift
extension HTMLNode {
    public static let defaultNotationAttribute = "data-froloth-math-notation"

    public func normalizeMath(notationAttribute: String = HTMLNode.defaultNotationAttribute)
    public func normalizeMath(in elements: [HTMLNode], notationAttribute: String = HTMLNode.defaultNotationAttribute)
    public func normalizeImageSources(base: WebURL?)
    public func normalizeImageSources(in elements: [HTMLNode], base: WebURL?)
    public func normalizeFootnotes(base: WebURL, notationAttribute: String = HTMLNode.defaultNotationAttribute)
    public func normalizeLinks(base: WebURL?)
    public func normalizePictures()
}
```

Notes:
- `normalizeMath` replaces outermost KaTeX, MathJax (`mjx-container`), MathML (`math`), and `script[type^="math/tex"]` elements with `<span <notationAttribute>="inline|display">...</span>`.
- `normalizeFootnotes` replaces same-page footnote links with `<span <notationAttribute>="n">` and appends `<div <notationAttribute>="note-n">` blocks.
- Always pass the exact same lowercase `notationAttribute` to `HTMLMarkdownConverter.convert` when converting normalized trees.

### HTML to Markdown (`Markdown/HTMLMarkdownConverter.swift`)

Swift port of Turndown 7.2.5 and `turndown-plugin-gfm` 1.0.2.

```swift
public struct HTMLMarkdownResult: Sendable, Equatable {
    public var markdown: String
    public var imageURLs: [String: String]
    public init(markdown: String, imageURLs: [String: String] = [:])
}

public enum HTMLMarkdownConverter {
    public static func convert(
        _ html: String,
        baseURL: URL? = nil,
        imageMarker: String? = nil,
        centersTableColumns: Bool = false,
        notationAttribute: String = HTMLNode.defaultNotationAttribute
    ) -> HTMLMarkdownResult

    public static func convert(
        _ root: HTMLNode,
        baseURL: URL? = nil,
        imageMarker: String? = nil,
        centersTableColumns: Bool = false,
        notationAttribute: String = HTMLNode.defaultNotationAttribute
    ) -> HTMLMarkdownResult
}
```

Behavior details:
- Both overloads convert the **children** of `root` (or the HTML fragment), not the root element itself.
- `convert(_ root: HTMLNode, ...)` clones into an internal tree and **leaves the caller's `HTMLNode` tree unchanged**.
- With `baseURL != nil`, the converter automatically runs extraction normalization (math, footnotes, HTTP/HTTPS absolute links and images, lazy-loaded `data-src`/`srcset`, `<picture>`). With `baseURL == nil`, input is converted as-is.
- With a non-empty `imageMarker`, each image destination becomes `<imageMarker><n>-end` (1-based), and `imageURLs` maps every marker that survives in `markdown` to its URL.
- `centersTableColumns: false` (default) matches Turndown GFM by emitting centered-column tables as raw HTML; `true` emits pipe tables with `:-:` alignment delimiters.

### WHATWG URL & Auxiliary Helpers (`Markdown/WebURL.swift`, `Markdown/MarkdownText.swift`, `Article/ReadabilityJSON.swift`)

```swift
public struct WebURL: Sendable {
    public internal(set) var scheme: String
    public internal(set) var username: String
    public internal(set) var password: String
    public internal(set) var host: String
    public internal(set) var port: Int?
    public internal(set) var path: [String]
    public internal(set) var query: String?
    public internal(set) var fragment: String?

    public var href: String
    public var hrefWithoutFragment: String
    public var hash: String

    public static func parse(_ input: String, base: WebURL? = nil) -> WebURL?
    public static func absolute(_ value: String?, base: WebURL?) -> String?
    public static func decodeURIComponent(_ text: String) -> String?
}
```

- `WebURL` implements WHATWG URL parsing/serialization strictly for `http` and `https` schemes (returns `nil` for other schemes or invalid inputs).
- Auxiliary lower-level public types also exist for JS-compatible internals: `JSText` (ECMAScript whitespace/ASCII string utilities) and `JSONParser` / `JSONValue` / `JavaScriptError` (strict RFC 8259 JSON parser used by Readability JSON-LD extraction).

## Minimal Runnable Snippets

### 1. Parse, Query with CSS Selectors, and Convert to Markdown

```swift
import Foundation
import FrolothHTML

let html = """
<!doctype html>
<html><body>
  <article class="post">
    <h1>Hello FrolothHTML</h1>
    <p>Visit <a href="/docs">docs</a> for <strong>details</strong>.</p>
  </article>
</body></html>
"""

let doc = HTMLParser.parse(html)
if let article = try doc.querySelector("article.post") {
    let result = HTMLMarkdownConverter.convert(
        article,
        baseURL: URL(string: "https://example.com/blog/post")
    )
    print(result.markdown)
}
```

### 2. Readability Extraction Without Mutating the Original DOM

```swift
import Foundation
import FrolothHTML

func extractArticle(from html: String, url: URL) throws -> (title: String, markdown: String)? {
    let original = HTMLParser.parse(html)
    guard Readability.isProbablyReaderable(original) else { return nil }

    // Clone before Readability.parse because it mutates the passed tree in place.
    let workingCopy = original.deepCopy()
    guard let article = try Readability.parse(workingCopy, url: url) else { return nil }

    let md = HTMLMarkdownConverter.convert(article.content, baseURL: url).markdown
    return (article.title, md)
}
```

### 3. Custom `notationAttribute` + Image Markers Across Concurrency Boundaries

```swift
import Foundation
import FrolothHTML

struct ExtractedMarkdown: Sendable {
    let markdown: String
    let imageURLs: [String: String]
}

func convertInBackground(html: String, baseURL: URL) async -> ExtractedMarkdown {
    await Task.detached {
        let attr = "data-app-math"
        let doc = HTMLParser.parse(html)
        if let body = doc.bodyElement {
            body.normalizeMath(notationAttribute: attr)
            if let webBase = WebURL.parse(baseURL.absoluteString) {
                body.normalizeFootnotes(base: webBase, notationAttribute: attr)
            }
            let result = HTMLMarkdownConverter.convert(
                body,
                imageMarker: "froloth-img-",
                centersTableColumns: true,
                notationAttribute: attr
            )
            return ExtractedMarkdown(markdown: result.markdown, imageURLs: result.imageURLs)
        }
        return ExtractedMarkdown(markdown: "", imageURLs: [:])
    }.value
}
```

### 4. Fragment Parsing and Tokenization

```swift
import FrolothHTML

let nodes = HTMLParser.parseFragment(
    "<tr><td>Cell</td></tr>",
    context: HTMLFragmentContext(localName: "tbody")
)
let cellText = nodes.first?.textContent

var tokenizer = HTMLTokenizer("<p class=\"lead\">Hi &amp; bye</p>")
while let token = tokenizer.nextToken() {
    // Handle .startTag, .character, .endTag, .comment, .doctype
    _ = token
}
```
