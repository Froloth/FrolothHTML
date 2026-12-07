// This file is part of the Swift port of Mozilla Readability 0.6.0 (https://github.com/mozilla/readability,
// tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49), plan N5 and ADR-0004.
// Changes: the `Readability` object of `Readability.js` became the class `ReadabilityParser`, which works on
// the `HTMLNode` tree of `FrolothHTML`. The expandos of the original (`readability` scores and
// `_readabilityDataTable`) are tables keyed by node. The methods of the original are spread over the
// extensions `ReadabilityParser+*.swift`. Where the original calls the DOM, the helpers of
// `ReadabilityParser+DOM.swift` give the same result without recursion.
//
// Readability is
//
//   Copyright (c) 2010 Arc90 Inc
//
//   Licensed under the Apache License, Version 2.0 (the "License");
//   you may not use this file except in compliance with the License.
//   You may obtain a copy of the License at
//
//       http://www.apache.org/licenses/LICENSE-2.0
//
//   Unless required by applicable law or agreed to in writing, software
//   distributed under the License is distributed on an "AS IS" BASIS,
//   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//   See the License for the specific language governing permissions and
//   limitations under the License.

import Foundation

/// One run of `new Readability(document, options).parse()`.
final class ReadabilityParser {
    static let flagStripUnlikelys = 0x1
    static let flagWeightClasses = 0x2
    static let flagCleanConditionally = 0x4

    /// The metadata of `_getArticleMetadata`. A nil field is JavaScript `undefined` or `null`; an empty
    /// string is kept as it is, because the original reads both as false but returns the value.
    struct Metadata {
        var title: String?
        var byline: String?
        var excerpt: String?
        var siteName: String?
        var publishedTime: String?
    }

    struct Score {
        let node: HTMLNode
        var value: Double
    }

    struct Attempt {
        let content: HTMLNode
        let textLength: Int
    }

    let document: HTMLNode
    let maxElemsToParse: Int
    let nbTopCandidates: Int
    let charThreshold: Int
    let classesToPreserve: [String]
    let keepClasses: Bool
    let disableJSONLD: Bool
    let linkDensityModifier: Double
    /// `document.documentURI`, parsed, or nil when the document has no http or https URL.
    let documentURL: WebURL?

    var flags = flagStripUnlikelys | flagWeightClasses | flagCleanConditionally
    var articleTitle = ""
    var articleByline: String?
    var articleDir: String?
    var articleLang: String?
    var attempts: [Attempt] = []
    var metadata = Metadata()
    /// `node.readability.contentScore` of the nodes that Readability has initialized.
    var scores: [ObjectIdentifier: Score] = [:]
    /// The tables with `_readabilityDataTable` set to true.
    var dataTables: [ObjectIdentifier: HTMLNode] = [:]
    /// The last known child index per parent, for sibling lookups.
    var indexHints: [ObjectIdentifier: Int] = [:]
    /// The text lengths, densities, and counts of the subtrees; see `ReadabilityParser+Stats.swift`.
    /// A value keeps its node alive: the key is the address of the node, which a freed node could give to a new one.
    var statsCache: [ObjectIdentifier: CachedStats] = [:]

    init(document: HTMLNode, url: URL?, options: ReadabilityOptions) {
        self.document = document
        maxElemsToParse = options.maxElemsToParse
        nbTopCandidates = options.nbTopCandidates == 0 ? 5 : options.nbTopCandidates
        charThreshold = options.charThreshold == 0 ? 500 : options.charThreshold
        classesToPreserve = ["page"] + options.classesToPreserve
        keepClasses = options.keepClasses
        disableJSONLD = options.disableJSONLD
        linkDensityModifier = options.linkDensityModifier.isNaN ? 0 : options.linkDensityModifier
        documentURL = url.flatMap { WebURL.parse($0.absoluteString) }
    }

    func flagIsActive(_ flag: Int) -> Bool { flags & flag > 0 }

    func removeFlag(_ flag: Int) { flags &= ~flag }

    /// `parse()`.
    func parse() throws(ReadabilityError) -> ReadabilityArticle? {
        guard let root = document.documentElement else { return nil }
        if maxElemsToParse > 0 {
            let count = countElements(root)
            if count > maxElemsToParse { throw ReadabilityError.tooManyElements(count) }
        }
        unwrapNoscriptImages()
        let jsonLD = disableJSONLD ? Metadata() : getJSONLD()
        removeScripts()
        prepDocument()
        var meta = getArticleMetadata(jsonLD)
        metadata = meta
        articleTitle = meta.title ?? ""
        guard let articleContent = grabArticle() else { return nil }
        postProcessContent(articleContent)
        if (meta.excerpt ?? "").isEmpty {
            if let paragraph = firstDescendant(of: articleContent, named: "p") {
                meta.excerpt = JSText.trim(ReadabilityText.textContent(paragraph))
            }
        }
        let text = ReadabilityText.textContent(articleContent)
        guard let page = articleContent.children.first(where: \.isElement) else { return nil }
        removeFromParent(page)
        let byline = (meta.byline ?? "").isEmpty ? articleByline : meta.byline
        let siteName = (meta.siteName ?? "").isEmpty ? nil : meta.siteName
        return ReadabilityArticle(
            title: articleTitle, byline: byline, dir: articleDir, lang: articleLang, content: page,
            textContent: text, length: text.utf16.count, excerpt: meta.excerpt, siteName: siteName,
            publishedTime: meta.publishedTime
        )
    }

    /// `parse()` and `getElementsByTagName("*").length`: the elements under the document, template contents
    /// excluded.
    private func countElements(_ root: HTMLNode) -> Int {
        var count = 0
        var stack = [root]
        while let node = stack.popLast() {
            count += 1
            for child in node.children where child.isElement { stack.append(child) }
        }
        return count
    }

    /// The `body` element of the document: the first `body` or `frameset` child of the root element.
    var body: HTMLNode? {
        document.documentElement?.children.first {
            $0.isElement && $0.namespace == .html && ($0.localName == "body" || $0.localName == "frameset")
        }
    }
}
