import Foundation

// The case names are the HTML element names, so one-letter names such as `a` and `p` stay.
// swiftlint:disable identifier_name
/// The element names the tree builder tests for.
/// Any other name maps to `.unknown`. The same value serves HTML, SVG, and MathML elements;
/// the namespace of the node tells them apart.
enum HTMLTag: UInt8, CaseIterable {
    case unknown
    case a, address, applet, area, article, aside, b, base, basefont, bgsound, big, blockquote, body, br
    case button, caption, center, code, col, colgroup, dd, desc, details, dialog, dir, div, dl, dt, em, embed
    case fieldset, figcaption, figure, font, footer, form, frame, frameset, h1, h2, h3, h4, h5, h6, head
    case header, hgroup, hr, html, i, iframe, image, img, input, keygen, li, link, listing, main, malignmark
    case marquee, math, menu, meta, mglyph, mi, mn, mo, ms, mtext, nav, nobr, noembed, noframes, noscript
    case object, ol, optgroup, option, p, param, plaintext, pre, rb, rp, rt, rtc, ruby, s, script, search
    case section, select, selectedcontent, small, source, span, strike, strong, style, sub, summary, sup
    case svg, table, tbody, td, template, textarea, tfoot, th, thead, title, tr, track, tt, u, ul, wbr, xmp
    case `var`
    case annotationXML
    case foreignObject
    // swiftlint:enable identifier_name

    /// The lowercase tag names, indexed by raw value.
    private static let names: [String] = allCases.map { tag in
        switch tag {
        case .unknown: "#unknown"
        case .annotationXML: "annotation-xml"
        case .foreignObject: "foreignobject"
        default: String(describing: tag)
        }
    }

    private static let byName: [String: HTMLTag] = {
        var result: [String: HTMLTag] = [:]
        for tag in allCases where tag != .unknown { result[tag.name] = tag }
        return result
    }()

    /// The lowercase tag name.
    var name: String { Self.names[Int(rawValue)] }

    /// The tag of a lowercase tag name.
    static func lookup(_ name: String) -> HTMLTag { byName[name] ?? .unknown }

    var isHeading: Bool {
        switch self {
        case .h1, .h2, .h3, .h4, .h5, .h6: true
        default: false
        }
    }

    /// The formatting elements of the list of active formatting elements.
    var isFormatting: Bool {
        switch self {
        case .a, .b, .big, .code, .em, .font, .i, .nobr, .s, .small, .strike, .strong, .tt, .u: true
        default: false
        }
    }

    /// The HTML elements of the "special" category.
    var isSpecialHTML: Bool {
        switch self {
        case .address, .applet, .area, .article, .aside, .base, .basefont, .bgsound, .blockquote, .body, .br,
             .button, .caption, .center, .col, .colgroup, .dd, .details, .dialog, .dir, .div, .dl, .dt, .embed,
             .fieldset, .figcaption, .figure, .footer, .form, .frame, .frameset, .h1, .h2, .h3, .h4, .h5, .h6,
             .head, .header, .hgroup, .hr, .html, .iframe, .img, .input, .keygen, .li, .link, .listing, .main,
             .marquee, .menu, .meta, .nav, .noembed, .noframes, .noscript, .object, .ol, .p, .param, .plaintext,
             .pre, .script, .search, .section, .select, .source, .style, .summary, .table, .tbody, .td,
             .template, .textarea, .tfoot, .th, .thead, .title, .tr, .track, .ul, .wbr, .xmp:
            true
        default: false
        }
    }

    /// The tags that end the list of the generate implied end tags algorithm.
    var isImpliedEndTag: Bool {
        switch self {
        case .dd, .dt, .li, .optgroup, .option, .p, .rb, .rp, .rt, .rtc: true
        default: false
        }
    }

    /// The elements of the MathML text integration points.
    var isMathMLTextPoint: Bool {
        switch self {
        case .mi, .mo, .mn, .ms, .mtext: true
        default: false
        }
    }

    /// The start tags that leave foreign content.
    var breaksOutOfForeign: Bool {
        switch self {
        case .b, .big, .blockquote, .body, .br, .center, .code, .dd, .div, .dl, .dt, .em, .embed, .h1, .h2, .h3,
             .h4, .h5, .h6, .head, .hr, .i, .img, .li, .listing, .menu, .meta, .nobr, .ol, .p, .pre, .ruby, .s,
             .small, .span, .strong, .strike, .sub, .sup, .table, .tt, .u, .ul, .var:
            true
        default: false
        }
    }
}
