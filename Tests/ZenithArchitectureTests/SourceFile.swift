import Foundation

/// One source file as the rules see it. `path` is relative to `Sources/`, so its first part is the module.
struct SourceFile {
    let path: String
    /// The lines as written.
    let lines: [String]
    /// The same lines with comments and the text of literals blanked out, so that neither can trip a rule.
    let code: [String]

    var module: String { String(path.prefix { $0 != "/" }) }

    init(path: String, text: String) {
        self.path = path
        lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        code = SwiftText.stripped(text).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// As `wc -l` counts, plus a last line that has no newline.
    var lineCount: Int { lines.last == "" ? lines.count - 1 : lines.count }
}

enum SwiftText {
    /// `source` with comments and the text of string and `#/…/#` regex literals turned into spaces. Newlines stay, so
    /// line numbers do not move, and so does the code inside `\( … )`. Bare `/…/` regex literals are not recognised.
    static func stripped(_ source: String) -> String {
        var lexer = Lexer(bytes: Array(source.utf8))
        lexer.code(untilClosingParenthesis: false)
        return String(decoding: lexer.output, as: UTF8.self)
    }

    private struct Lexer {
        let bytes: [UInt8]
        var output: [UInt8]
        var index = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
            output = bytes
        }

        func matches(_ text: String, at offset: Int = 0) -> Bool {
            var position = index + offset
            for byte in text.utf8 {
                guard position < bytes.count, bytes[position] == byte else { return false }
                position += 1
            }
            return true
        }

        /// Moves over `count` bytes, blanking them.
        mutating func blank(_ count: Int = 1) {
            for _ in 0..<count where index < bytes.count {
                if bytes[index] != UInt8(ascii: "\n") { output[index] = UInt8(ascii: " ") }
                index += 1
            }
        }

        mutating func code(untilClosingParenthesis: Bool) {
            var depth = 0
            while index < bytes.count {
                // Most bytes start nothing; checking them one by one keeps a debug build of this fast.
                switch bytes[index] {
                case UInt8(ascii: "/"), UInt8(ascii: "\""), UInt8(ascii: "#"), UInt8(ascii: "("), UInt8(ascii: ")"): break
                default:
                    index += 1
                    continue
                }
                if matches("//") {
                    while index < bytes.count, bytes[index] != UInt8(ascii: "\n") { blank() }
                } else if matches("/*") {
                    blockComment()
                } else if matches("\"") || matches("#") {
                    literal()
                } else {
                    if matches("(") { depth += 1 }
                    if matches(")") {
                        if depth == 0, untilClosingParenthesis { return }
                        depth -= 1
                    }
                    index += 1
                }
            }
        }

        mutating func blockComment() {
            var depth = 0
            repeat {
                if matches("/*") {
                    depth += 1
                    blank(2)
                } else if matches("*/") {
                    depth -= 1
                    blank(2)
                } else {
                    blank()
                }
            } while depth > 0 && index < bytes.count
        }

        /// A string, raw string or extended regex literal starting here; a `#` that starts neither is code.
        mutating func literal() {
            var hashes = 0
            while matches("#", at: hashes) { hashes += 1 }
            let pounds = String(repeating: "#", count: hashes)
            if hashes > 0, matches("/", at: hashes) {
                index += hashes + 1
                while index < bytes.count, !matches("/" + pounds) { blank() }
                index += hashes + 1
                return
            }
            guard matches("\"", at: hashes) else {
                index += max(hashes, 1)
                return
            }
            let quotes = matches("\"\"\"", at: hashes) ? "\"\"\"" : "\""
            index += hashes + quotes.count
            let escape = "\\" + pounds
            while index < bytes.count {
                if matches(quotes + pounds) {
                    index += quotes.count + hashes
                    return
                }
                if matches(escape + "(") {
                    blank(escape.count)
                    index += 1
                    code(untilClosingParenthesis: true)
                    index += 1
                } else if matches(escape) {
                    blank(escape.count + 1)
                } else {
                    blank()
                }
            }
        }
    }
}
