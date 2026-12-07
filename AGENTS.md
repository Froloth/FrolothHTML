# AGENTS.md

Contributor guide for `FrolothHTML` (Swift 6.2, iOS 16+, macOS 13+, pure Foundation with zero external dependencies).

## Build and Test

```sh
swift build
swift test
```

## Repository Layout

- `Sources/FrolothHTML/` — WHATWG HTML5 tokenizer, tree builder, `HTMLNode` DOM/serializer, CSS selector engine.
- `Sources/FrolothHTML/Article/` — Mozilla Readability 0.6.0 port (`Readability*`) and `ArticleNormalization.swift`.
- `Sources/FrolothHTML/Markdown/` — Turndown 7.2.5 + GFM port (`HTMLMarkdownConverter`, `MarkdownTree*`) and `WebURL`.
- `Tests/FrolothHTMLTests/` — Swift Testing suite + bundled upstream fixtures (`html5lib-tokenizer/`, `wpt-tree-construction/`, `readability-test-pages/`).
- `Tools/html-entities/` — Generator script for WHATWG named character reference tables.
- `THIRD_PARTY_LICENSES/` & `THIRD_PARTY.md` — Upstream license notices.
- `docs/ai-reference.md`, `llms.txt`, `context7.json`, `skills/frolothhtml/SKILL.md` — AI agent documentation and metadata.

## Rules for Contributors

1. Do **not** edit upstream fixture or license corpora (`Tests/FrolothHTMLTests/html5lib-tokenizer/`, `Tests/FrolothHTMLTests/wpt-tree-construction/`, `Tests/FrolothHTMLTests/readability-test-pages/`, `THIRD_PARTY_LICENSES/`) unless intentionally updating an upstream port.
2. Keep `FrolothHTML` pure Foundation: do not introduce WebKit, libxml2, JavaScriptCore, or third-party SwiftPM dependencies.
3. Preserve `HTMLNode` reference semantics and `Readability.parse(_:url:options:)` in-place mutation compatibility with Readability.js.
4. Keep `HTMLNode.defaultNotationAttribute` (`"data-froloth-math-notation"`) behavior consistent across `ArticleNormalization` and `HTMLMarkdownConverter`.
5. Update `docs/ai-reference.md`, `llms.txt`, and `skills/frolothhtml/SKILL.md` whenever public API signatures change.
