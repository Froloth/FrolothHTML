// This file is the public interface of the Swift port of Mozilla Readability 0.6.0
// (https://github.com/mozilla/readability, tag 0.6.0, commit 04fd32f72b448c12b02ba6c40928b67e510bac49),
// plan N5 and ADR-0004. The algorithm is in `ReadabilityParser*.swift` and `ReadabilityReaderable.swift`.
// Changes: the option and result names of `Readability.js` and `Readability-readerable.js` became Swift types
// that work on the `HTMLNode` tree.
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

/// The options of `new Readability(document, options)`. The defaults are the defaults of Readability 0.6.0.
public struct ReadabilityOptions: Sendable, Equatable {
    /// `maxElemsToParse`: the parse throws when the document has more elements. 0 is no limit.
    public var maxElemsToParse: Int
    /// `nbTopCandidates`: the number of top candidates to compare.
    public var nbTopCandidates: Int
    /// `charThreshold`: the article text length below which the parse retries with fewer flags.
    public var charThreshold: Int
    /// `classesToPreserve`: classes to keep when `keepClasses` is false, in addition to `page`.
    public var classesToPreserve: [String]
    /// `keepClasses`: whether to keep all `class` attributes.
    public var keepClasses: Bool
    /// `disableJSONLD`: whether to skip the metadata of `script[type="application/ld+json"]`.
    public var disableJSONLD: Bool
    /// `linkDensityModifier`: added to the link density limit of `_cleanConditionally`.
    public var linkDensityModifier: Double

    public init(
        maxElemsToParse: Int = 0,
        nbTopCandidates: Int = 5,
        charThreshold: Int = 500,
        classesToPreserve: [String] = [],
        keepClasses: Bool = false,
        disableJSONLD: Bool = false,
        linkDensityModifier: Double = 0
    ) {
        self.maxElemsToParse = maxElemsToParse
        self.nbTopCandidates = nbTopCandidates
        self.charThreshold = charThreshold
        self.classesToPreserve = classesToPreserve
        self.keepClasses = keepClasses
        self.disableJSONLD = disableJSONLD
        self.linkDensityModifier = linkDensityModifier
    }
}

/// The result of `Readability.parse()`.
public struct ReadabilityArticle {
    /// `title`. Readability always gives a string, which can be empty.
    public var title: String
    /// `byline`
    public var byline: String?
    /// `dir`: the `dir` attribute of the article candidate or its ancestors.
    public var dir: String?
    /// `lang`: the `lang` attribute of the document element.
    public var lang: String?
    /// The article element: the `div` with `id="readability-page-1"` and `class="page"` that
    /// `content` serializes in Readability.js. It has no parent. Pass it to `HTMLMarkdownConverter.convert(_:)`
    /// or read its `textContent`.
    public var content: HTMLNode
    /// `textContent` of `content`.
    public var textContent: String
    /// `length`: the length of `textContent` in UTF-16 code units, as in JavaScript.
    public var length: Int
    /// `excerpt`: the description metadata, or the trimmed text of the first paragraph of the article.
    /// It is nil when there is neither.
    public var excerpt: String?
    /// `siteName`
    public var siteName: String?
    /// `publishedTime`
    public var publishedTime: String?

    public init(
        title: String, byline: String?, dir: String?, lang: String?, content: HTMLNode,
        textContent: String, length: Int, excerpt: String?, siteName: String?, publishedTime: String?
    ) {
        self.title = title
        self.byline = byline
        self.dir = dir
        self.lang = lang
        self.content = content
        self.textContent = textContent
        self.length = length
        self.excerpt = excerpt
        self.siteName = siteName
        self.publishedTime = publishedTime
    }
}

public enum ReadabilityError: Error, Equatable {
    /// The document has more elements than `maxElemsToParse` (`Aborting parsing document; n elements found`).
    case tooManyElements(Int)
}

/// The generic article extraction of Mozilla Readability 0.6.0, without site rules.
public enum Readability {
    /// `new Readability(document, options).parse()`.
    ///
    /// - Parameters:
    ///   - document: A document node from `HTMLParser.parse(_:options:)`. The parse changes this tree, as
    ///     Readability.js changes its document. Parse the HTML again to keep an unchanged tree.
    ///   - url: The URL of the document (`document.documentURI`). The parse resolves relative links and
    ///     images against it, or against the `href` of the first `base` element resolved against it.
    ///     Without a URL, relative URLs stay unchanged.
    ///   - options: The Readability options.
    /// - Returns: The article, or nil when Readability.js returns null.
    public static func parse(
        _ document: HTMLNode, url: URL?, options: ReadabilityOptions = ReadabilityOptions()
    ) throws(ReadabilityError) -> ReadabilityArticle? {
        try ReadabilityParser(document: document, url: url, options: options).parse()
    }

    /// `isProbablyReaderable(document, { minContentLength, minScore })` of `Readability-readerable.js`
    /// with the default visibility check. It does not change the tree.
    public static func isProbablyReaderable(
        _ document: HTMLNode, minContentLength: Int = 140, minScore: Double = 20
    ) -> Bool {
        ReadabilityReaderable.check(document, minContentLength: minContentLength, minScore: minScore)
    }
}
