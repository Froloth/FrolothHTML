import Foundation

/// The name adjustments of foreign content (WHATWG HTML §13.2.6.5).
enum HTMLForeignNames {
    static let svgTags: [String: String] = Dictionary(uniqueKeysWithValues: [
        "altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform",
        "clipPath", "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix",
        "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feDropShadow", "feFlood", "feFuncA",
        "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology",
        "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence",
        "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath"
    ].map { ($0.lowercased(), $0) })

    static let svgAttributes: [String: String] = Dictionary(uniqueKeysWithValues: [
        "attributeName", "attributeType", "baseFrequency", "baseProfile", "calcMode", "clipPathUnits",
        "diffuseConstant", "edgeMode", "filterUnits", "glyphRef", "gradientTransform", "gradientUnits",
        "kernelMatrix", "kernelUnitLength", "keyPoints", "keySplines", "keyTimes", "lengthAdjust",
        "limitingConeAngle", "markerHeight", "markerUnits", "markerWidth", "maskContentUnits", "maskUnits",
        "numOctaves", "pathLength", "patternContentUnits", "patternTransform", "patternUnits", "pointsAtX",
        "pointsAtY", "pointsAtZ", "preserveAlpha", "preserveAspectRatio", "primitiveUnits", "refX", "refY",
        "repeatCount", "repeatDur", "requiredExtensions", "requiredFeatures", "specularConstant",
        "specularExponent", "spreadMethod", "startOffset", "stdDeviation", "stitchTiles", "surfaceScale",
        "systemLanguage", "tableValues", "targetX", "targetY", "textLength", "viewBox", "viewTarget",
        "xChannelSelector", "yChannelSelector", "zoomAndPan"
    ].map { ($0.lowercased(), $0) })

    /// Adjusts the attributes of a foreign element token: the MathML or SVG case fixes and the
    /// foreign attribute namespaces.
    static func adjust(_ attributes: [HTMLTokenAttribute], namespace: HTMLNamespace) -> [HTMLAttribute] {
        attributes.map { attribute in
            var name = attribute.name
            switch namespace {
            case .mathML where name == "definitionurl": name = "definitionURL"
            case .svg: name = svgAttributes[name] ?? name
            default: break
            }
            return foreign(name, attribute.value)
        }
    }

    private static func foreign(_ name: String, _ value: String) -> HTMLAttribute {
        switch name {
        case "xlink:actuate", "xlink:arcrole", "xlink:href", "xlink:role", "xlink:show", "xlink:title",
             "xlink:type":
            HTMLAttribute(namespace: .xlink, name: String(name.dropFirst(6)), value: value)
        case "xml:lang", "xml:space":
            HTMLAttribute(namespace: .xml, name: String(name.dropFirst(4)), value: value)
        case "xmlns":
            HTMLAttribute(namespace: .xmlns, name: "xmlns", value: value)
        case "xmlns:xlink":
            HTMLAttribute(namespace: .xmlns, name: "xlink", value: value)
        default:
            HTMLAttribute(name: name, value: value)
        }
    }
}
