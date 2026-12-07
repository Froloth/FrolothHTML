import Foundation

// The markup declaration, comment, and DOCTYPE states.

extension HTMLTokenizer {
    mutating func emitComment() {
        flushText()
        queue.append(.comment(ASCII.string(comment)))
    }

    /// Emits the comment and ends the stream: the end of the input came inside a comment.
    mutating func emitCommentAtEnd() {
        emitComment()
        finish()
    }

    mutating func bogusCommentState() {
        let char = next()
        switch char {
        case ASCII.greater:
            state = .data
            emitComment()
        case ASCII.eof: emitCommentAtEnd()
        case ASCII.nul: comment.append(contentsOf: ASCII.replacement)
        default: comment.append(UInt8(truncatingIfNeeded: char))
        }
    }

    /// True when the bytes at `pos` spell `word` in any ASCII case.
    private func matches(_ word: String) -> Bool {
        var index = pos
        for expected in word.utf8 {
            guard index < bytes.count, ASCII.lowered(Int(bytes[index])) == expected else { return false }
            index += 1
        }
        return true
    }

    mutating func markupDeclarationOpenState() {
        comment.removeAll(keepingCapacity: true)
        if pos + 1 < bytes.count, bytes[pos] == UInt8(ASCII.dash), bytes[pos + 1] == UInt8(ASCII.dash) {
            pos += 2
            state = .commentStart
        } else if matches("doctype") {
            pos += 7
            state = .doctype
        } else if pos + 7 <= bytes.count, bytes[pos..<(pos + 7)].elementsEqual("[CDATA[".utf8) {
            if allowsCDATA {
                pos += 7
                state = .cdataSection
                return
            }
            // Outside foreign content a CDATA section is a bogus comment.
            comment.append(contentsOf: "[CDATA[".utf8)
            pos += 7
            state = .bogusComment
        } else {
            state = .bogusComment
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    mutating func commentState() {
        switch state {
        case .commentStart:
            switch next() {
            case ASCII.dash: state = .commentStartDash
            case ASCII.greater:
                state = .data
                emitComment()
            default: reconsume(.comment)
            }
        case .commentStartDash:
            switch next() {
            case ASCII.dash: state = .commentEnd
            case ASCII.greater:
                state = .data
                emitComment()
            case ASCII.eof: emitCommentAtEnd()
            default:
                comment.append(UInt8(ASCII.dash))
                reconsume(.comment)
            }
        case .comment:
            var buffer = comment
            comment = []
            let char = scan(into: &buffer, ASCII.less, ASCII.dash, ASCII.nul)
            comment = buffer
            switch char {
            case ASCII.less:
                comment.append(UInt8(ASCII.less))
                state = .commentLessThanSign
            case ASCII.dash: state = .commentEndDash
            case ASCII.eof: emitCommentAtEnd()
            default: comment.append(contentsOf: ASCII.replacement)
            }
        default: commentTailState()
        }
    }

    // The comment less-than sign and comment end states. The branches mirror the specification.
    // swiftlint:disable:next cyclomatic_complexity
    private mutating func commentTailState() {
        switch state {
        case .commentLessThanSign:
            switch next() {
            case ASCII.bang:
                comment.append(UInt8(ASCII.bang))
                state = .commentLessThanSignBang
            case ASCII.less: comment.append(UInt8(ASCII.less))
            default: reconsume(.comment)
            }
        case .commentLessThanSignBang:
            if next() == ASCII.dash { state = .commentLessThanSignBangDash } else { reconsume(.comment) }
        case .commentLessThanSignBangDash:
            if next() == ASCII.dash { state = .commentLessThanSignBangDashDash } else { reconsume(.commentEndDash) }
        case .commentLessThanSignBangDashDash:
            state = .commentEnd
        case .commentEndDash:
            switch next() {
            case ASCII.dash: state = .commentEnd
            case ASCII.eof: emitCommentAtEnd()
            default:
                comment.append(UInt8(ASCII.dash))
                reconsume(.comment)
            }
        case .commentEnd:
            switch next() {
            case ASCII.greater:
                state = .data
                emitComment()
            case ASCII.bang: state = .commentEndBang
            case ASCII.dash: comment.append(UInt8(ASCII.dash))
            case ASCII.eof: emitCommentAtEnd()
            default:
                comment.append(contentsOf: "--".utf8)
                reconsume(.comment)
            }
        default:
            switch next() {
            case ASCII.dash:
                comment.append(contentsOf: "--!".utf8)
                state = .commentEndDash
            case ASCII.greater:
                state = .data
                emitComment()
            case ASCII.eof: emitCommentAtEnd()
            default:
                comment.append(contentsOf: "--!".utf8)
                reconsume(.comment)
            }
        }
    }

    // MARK: DOCTYPE

    mutating func beginDoctype() {
        doctypeName = nil
        publicID = nil
        systemID = nil
        forceQuirks = false
    }

    mutating func emitDoctype() {
        flushText()
        queue.append(.doctype(
            name: doctypeName.map { ASCII.string($0) },
            publicID: publicID.map { ASCII.string($0) },
            systemID: systemID.map { ASCII.string($0) },
            forceQuirks: forceQuirks
        ))
    }

    /// Emits the DOCTYPE with the quirks flag set and ends the stream.
    mutating func emitDoctypeAtEnd() {
        forceQuirks = true
        emitDoctype()
        finish()
    }

    mutating func emitQuirksDoctype() {
        forceQuirks = true
        state = .data
        emitDoctype()
    }

    mutating func doctypeState() {
        switch state {
        case .doctype:
            let char = next()
            if ASCII.isWhitespace(char) {
                state = .beforeDoctypeName
            } else if char == ASCII.eof {
                beginDoctype()
                emitDoctypeAtEnd()
            } else {
                reconsume(.beforeDoctypeName)
            }
        case .beforeDoctypeName: beforeDoctypeNameState()
        case .doctypeName: doctypeNameState()
        case .afterDoctypeName: afterDoctypeNameState()
        case .bogusDoctype: bogusDoctypeState()
        default: doctypeIdentifierState()
        }
    }

    private mutating func beforeDoctypeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: break
        case ASCII.greater:
            beginDoctype()
            emitQuirksDoctype()
        case ASCII.eof:
            beginDoctype()
            emitDoctypeAtEnd()
        case ASCII.nul:
            beginDoctype()
            doctypeName = ASCII.replacement
            state = .doctypeName
        default:
            beginDoctype()
            doctypeName = [ASCII.lowered(char)]
            state = .doctypeName
        }
    }

    private mutating func doctypeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: state = .afterDoctypeName
        case ASCII.greater:
            state = .data
            emitDoctype()
        case ASCII.eof: emitDoctypeAtEnd()
        case ASCII.nul: doctypeName?.append(contentsOf: ASCII.replacement)
        default: doctypeName?.append(ASCII.lowered(char))
        }
    }

    private mutating func afterDoctypeNameState() {
        let char = next()
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space: break
        case ASCII.greater:
            state = .data
            emitDoctype()
        case ASCII.eof: emitDoctypeAtEnd()
        default:
            pos -= 1
            if matches("public") {
                pos += 6
                state = .afterDoctypePublicKeyword
            } else if matches("system") {
                pos += 6
                state = .afterDoctypeSystemKeyword
            } else {
                forceQuirks = true
                state = .bogusDoctype
            }
        }
    }

    private mutating func bogusDoctypeState() {
        switch next() {
        case ASCII.greater:
            state = .data
            emitDoctype()
        case ASCII.eof:
            emitDoctype()
            finish()
        default: break
        }
    }

    /// Starts a public (`system == false`) or system identifier for a quote character.
    private mutating func openIdentifier(quote: Int, system: Bool) {
        if system { systemID = [] } else { publicID = [] }
        if system {
            state = quote == ASCII.quote ? .doctypeSystemIdentifierDoubleQuoted : .doctypeSystemIdentifierSingleQuoted
        } else {
            state = quote == ASCII.quote ? .doctypePublicIdentifierDoubleQuoted : .doctypePublicIdentifierSingleQuoted
        }
    }

    // The states between the DOCTYPE name and the end: keywords, quotes, and identifiers.
    // The branches mirror the specification.
    // swiftlint:disable:next cyclomatic_complexity
    private mutating func doctypeIdentifierState() {
        let current = state
        let char = next()
        switch current {
        case .doctypePublicIdentifierDoubleQuoted, .doctypePublicIdentifierSingleQuoted,
             .doctypeSystemIdentifierDoubleQuoted, .doctypeSystemIdentifierSingleQuoted:
            quotedIdentifier(char, in: current)
            return
        default: break
        }
        let isSystemSide = current == .afterDoctypeSystemKeyword || current == .beforeDoctypeSystemIdentifier
        let isBetween = current == .betweenDoctypePublicAndSystemIdentifiers
            || current == .afterDoctypePublicIdentifier
        switch char {
        case ASCII.tab, ASCII.newline, ASCII.formFeed, ASCII.space:
            switch current {
            case .afterDoctypePublicKeyword: state = .beforeDoctypePublicIdentifier
            case .afterDoctypePublicIdentifier: state = .betweenDoctypePublicAndSystemIdentifiers
            case .afterDoctypeSystemKeyword: state = .beforeDoctypeSystemIdentifier
            default: break
            }
        case ASCII.quote, ASCII.apostrophe:
            if current == .afterDoctypeSystemIdentifier {
                reconsume(.bogusDoctype)
            } else if isSystemSide || isBetween {
                openIdentifier(quote: char, system: true)
            } else {
                openIdentifier(quote: char, system: false)
            }
        case ASCII.greater:
            if current == .afterDoctypeSystemIdentifier || current == .afterDoctypePublicIdentifier
                || current == .betweenDoctypePublicAndSystemIdentifiers {
                state = .data
                emitDoctype()
            } else {
                emitQuirksDoctype()
            }
        case ASCII.eof: emitDoctypeAtEnd()
        default:
            if current != .afterDoctypeSystemIdentifier { forceQuirks = true }
            reconsume(.bogusDoctype)
        }
    }

    private mutating func quotedIdentifier(_ char: Int, in current: State) {
        let isDouble = current == .doctypePublicIdentifierDoubleQuoted
            || current == .doctypeSystemIdentifierDoubleQuoted
        let isSystem = current == .doctypeSystemIdentifierDoubleQuoted
            || current == .doctypeSystemIdentifierSingleQuoted
        switch char {
        case isDouble ? ASCII.quote : ASCII.apostrophe:
            state = isSystem ? .afterDoctypeSystemIdentifier : .afterDoctypePublicIdentifier
        case ASCII.greater: emitQuirksDoctype()
        case ASCII.eof: emitDoctypeAtEnd()
        default:
            let bytesToAdd = char == ASCII.nul ? ASCII.replacement : [UInt8(truncatingIfNeeded: char)]
            if isSystem { systemID?.append(contentsOf: bytesToAdd) } else { publicID?.append(contentsOf: bytesToAdd) }
        }
    }
}
