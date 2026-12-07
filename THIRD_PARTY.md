# Third-party test data

Paths in the fixture table are relative to `Tests/FrolothHTMLTests/`.

| Folder | Source | Commit | License |
|---|---|---|---|
| `html5lib-tokenizer/` | https://github.com/html5lib/html5lib-tests `tokenizer/` | `c5495c539ca8a79c3c5107f5f14010bcff9a35d5` | MIT (`html5lib-tokenizer/LICENSE`) |
| `wpt-tree-construction/` | https://github.com/web-platform-tests/wpt `html/syntax/parsing/resources/*.dat` | `db21de7256096cf5f8124137e6996782b62dfa89` | BSD-3-Clause (`wpt-tree-construction/LICENSE.md`) |
| `readability-test-pages/` | https://github.com/mozilla/readability `test/test-pages/`, tag `0.6.0` | `04fd32f72b448c12b02ba6c40928b67e510bac49` | Apache-2.0 (`readability-test-pages/LICENSE.md`, the repository `LICENSE.md`) |

The files are unchanged copies. The tests read them as expected values.

`readability-test-pages/` holds the 128 page folders of the tag, each with `source.html`, `expected.html`, and
`expected-metadata.json`. The pages are copies of public web pages that the Readability project collected as test
input. Copyright (c) 2010 Arc90 Inc for Readability, licensed under
the Apache License 2.0. `SHA256SUMS` is not upstream: it records the digest of each copied file, and `ac21_4_inventory`
checks it. It was made on 2026-11-27 from the tag tarball with `shasum -a 256` in sorted path order.

## Ported source

`Sources/FrolothHTML/Article/` is a Swift port of Mozilla Readability 0.6.0
(https://github.com/mozilla/readability, tag `0.6.0`, commit `04fd32f72b448c12b02ba6c40928b67e510bac49`):
`Readability.js` and `Readability-readerable.js`. Copyright (c) 2010 Arc90 Inc, licensed under the Apache License,
Version 2.0. The license text is `THIRD_PARTY_LICENSES/Readability-LICENSE.txt`, a copy of `LICENSE.md` of the repository at that
tag. The upstream repository has no `NOTICE` file, so there is none to carry over.

Each ported file keeps the copyright and license notice in its header and states its changes there, as Apache
License section 4 requires. The files are `Readability.swift`, `ReadabilityParser*.swift`, `ReadabilityPatterns.swift`,
`ReadabilityText.swift`, `ReadabilityJSON.swift`, `ReadabilityInlineStyle.swift`, and `ReadabilityReaderable.swift`.
The changes common to all files: the code works on the `HTMLNode` tree of `FrolothHTML` instead of a browser DOM;
regular expressions became hand-written matchers; walks over the tree use an explicit stack; and the text lengths,
link density, and element counts that the original recomputes for each candidate are cached per subtree.
`ReadabilityPortTests.swift` checks the options and the limits of the port with values from Readability.js 0.6.0.

The converter in `Sources/FrolothHTML/Markdown/` ports Turndown 7.2.5 and turndown-plugin-gfm 1.0.2 to Swift.
Their MIT license notices are in [Turndown-LICENSE.txt](THIRD_PARTY_LICENSES/Turndown-LICENSE.txt)
and [turndown-plugin-gfm-LICENSE.txt](THIRD_PARTY_LICENSES/turndown-plugin-gfm-LICENSE.txt).

## HTML entity data

`Sources/FrolothHTML/HTMLEntities.swift` contains a generated representation of the named character references
in the [WHATWG HTML Living Standard](https://html.spec.whatwg.org/entities.json).
The source data is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
