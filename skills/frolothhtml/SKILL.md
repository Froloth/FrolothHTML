---
name: frolothhtml
description: Use when integrating or troubleshooting the FrolothHTML Swift package for pure-Swift HTML5 parsing, CSS selector queries, Mozilla Readability article extraction, DOM normalization, or Turndown/GFM HTML-to-Markdown conversion on iOS 16+ or macOS 13+ with Swift 6.2. Do not use for WebKit/WKWebView rendering or Markdown-to-HTML rendering.
---

# FrolothHTML Integration Skill

Pure Foundation Swift 6.2 library (`from: "0.2.0"`, iOS 16+ / macOS 13+) with zero WebKit, libxml2, or JavaScript runtime dependencies.

## References

- Full API signatures, selector grammar, and runnable snippets: [docs/ai-reference.md](../../docs/ai-reference.md)
- Concise index for LLM loaders: [llms.txt](../../llms.txt)

## Usage Checklist

1. **Respect concurrency boundaries (`HTMLNode` is non-`Sendable`)**
   - `HTMLNode` is a mutable reference class and `ReadabilityArticle` holds `content: HTMLNode`.
   - Perform `HTMLParser.parse`, DOM queries/mutations, `Readability.parse`, and `HTMLMarkdownConverter.convert` within a single actor or task, then return `Sendable` types (`HTMLMarkdownResult`, `String`, `WebURL`).
2. **Protect DOM trees before `Readability.parse`**
   - `Readability.isProbablyReaderable(_:minContentLength:minScore:)` is read-only.
   - `Readability.parse(_:url:options:)` mutates the passed `HTMLNode` tree in place (matching `Readability.js`). Call `document.deepCopy()` or re-parse the HTML string if you still need the original DOM.
   - Handle typed `ReadabilityError.tooManyElements(Int)` when `maxElemsToParse > 0`.
3. **Keep `notationAttribute` consistent**
   - Default attribute is `HTMLNode.defaultNotationAttribute` (`"data-froloth-math-notation"`).
   - If you run `normalizeMath(notationAttribute:)` or `normalizeFootnotes(base:notationAttribute:)` with a custom lowercase attribute name, pass the exact same `notationAttribute` to `HTMLMarkdownConverter.convert`.
4. **Understand `HTMLMarkdownConverter` options**
   - `convert(_ root: HTMLNode, ...)` converts the **children** of `root` and leaves the caller's `HTMLNode` tree unchanged.
   - Pass `baseURL` to run full extraction normalization (math, footnotes, HTTP/HTTPS link/image resolution, `data-src`/`srcset`, `<picture>`); omit `baseURL` to convert already-normalized HTML as-is.
   - Pass `imageMarker` to replace image destinations with `<marker><n>-end` and inspect `result.imageURLs`.
   - Set `centersTableColumns: true` only when you want centered-column tables rendered as GFM pipe tables (`:-:`) instead of Turndown's raw HTML fallback.
5. **Stay within the supported CSS selector subset**
   - `querySelector`, `querySelectorAll`, `matches`, and `closest` support selector lists, combinators (` `, `>`, `+`, `~`), type/`*`, `#id`, `.class`, attribute operators (`=`, `~=`, `^=`, `$=`, `*=`), and pseudo-classes `:is`, `:has`, `:nth-child`, `:scope`.
   - Any other pseudo-class, pseudo-element, namespace prefix, or attribute flag throws `HTMLSelectorError.unsupported`; invalid syntax throws `HTMLSelectorError.invalid`.
6. **Sanitize scripts explicitly when needed**
   - `HTMLParser.parse` retains `<script>` nodes per WHATWG HTML. Call `node.removeScriptingContent()` before rendering or exporting untrusted HTML (note `HTMLMarkdownConverter.convert(_ html: String, ...)` already strips scripting content).
