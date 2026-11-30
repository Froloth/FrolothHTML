// The lists of block, void, and meaningful-when-blank elements in `MTag` are ported from Turndown 7.2.5
// (https://github.com/mixmark-io/turndown): `blockElements`, `voidElements`, and `meaningfulWhenBlankElements`.
//
// Turndown is
//
//   MIT License
//
//   Copyright (c) 2017 Dom Christie
//
//   Permission is hereby granted, free of charge, to any person obtaining a copy
//   of this software and associated documentation files (the "Software"), to deal
//   in the Software without restriction, including without limitation the rights
//   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
//   copies of the Software, and to permit persons to whom the Software is
//   furnished to do so, subject to the following conditions:
//
//   The above copyright notice and this permission notice shall be included in all
//   copies or substantial portions of the Software.
//
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
//   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
//   SOFTWARE.

import Foundation

// The case names are HTML element names, so one-letter and two-letter names stay.
// swiftlint:disable identifier_name
/// The element names that the converter tests for. Any other name maps to `.other`.
///
/// A tag stands for the lowercase name in any namespace, as Turndown string filters compare
/// `nodeName.toLowerCase()`. Where Turndown compares an uppercase `nodeName`, only an HTML element
/// matches: see `MarkdownTree.upperTag(_:)`.
enum MTag: UInt8, CaseIterable {
    case other
    case a, address, area, article, aside, audio, b, base, blockquote, body, br, canvas, caption, center
    case code, col, colgroup, command, dd, del, dir, div, dl, dt, em, embed, fieldset, figcaption, figure
    case footer, form, frameset, h1, h2, h3, h4, h5, h6, header, hgroup, hr, html, i, iframe, img, input
    case isindex, keygen, li, link, main, menu, meta, nav, noframes, noscript, ol, output, p, param, pre
    case s, script, section, source, strike, strong, style, sub, sup, table, tbody, td, tfoot, th, thead
    case tr, track, ul, video, wbr
    // swiftlint:enable identifier_name

    private static let byName: [String: MTag] = {
        var result: [String: MTag] = [:]
        for tag in allCases where tag != .other { result[String(describing: tag)] = tag }
        return result
    }()

    /// The tag of a lowercase element name.
    static func lookup(_ lowercaseName: String) -> MTag { byName[lowercaseName] ?? .other }

    /// Turndown `blockElements`.
    var isBlock: Bool {
        switch self {
        case .address, .article, .aside, .audio, .blockquote, .body, .canvas, .center, .dd, .dir, .div, .dl, .dt,
             .fieldset, .figcaption, .figure, .footer, .form, .frameset, .h1, .h2, .h3, .h4, .h5, .h6, .header,
             .hgroup, .hr, .html, .isindex, .li, .main, .menu, .nav, .noframes, .noscript, .ol, .output, .p, .pre,
             .section, .table, .tbody, .td, .tfoot, .th, .thead, .tr, .ul:
            true
        default: false
        }
    }

    /// Turndown `voidElements`.
    var isVoid: Bool {
        switch self {
        case .area, .base, .br, .col, .command, .embed, .hr, .img, .input, .keygen, .link, .meta, .param, .source,
             .track, .wbr:
            true
        default: false
        }
    }

    /// Turndown `meaningfulWhenBlankElements`.
    var isMeaningfulWhenBlank: Bool {
        switch self {
        case .a, .table, .thead, .tbody, .tfoot, .th, .td, .iframe, .script, .audio, .video: true
        default: false
        }
    }

    var headingLevel: Int {
        switch self {
        case .h1: 1
        case .h2: 2
        case .h3: 3
        case .h4: 4
        case .h5: 5
        case .h6: 6
        default: 0
        }
    }
}
