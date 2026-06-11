import AppKit

enum CodeHighlighter {
    private struct LanguageSpec {
        let keywords: Set<String>
        let lineComments: [String]
        let blockComment: (start: String, end: String)?
        let stringDelimiters: Set<Character>
    }

    private static let specs: [String: LanguageSpec] = {
        var specs: [String: LanguageSpec] = [:]

        func register(_ aliases: [String], _ spec: LanguageSpec) {
            for alias in aliases {
                specs[alias] = spec
            }
        }

        register(["swift"], LanguageSpec(
            keywords: ["let", "var", "func", "class", "struct", "enum", "protocol", "extension", "import", "if", "else", "guard", "switch", "case", "default", "for", "while", "repeat", "return", "break", "continue", "throw", "throws", "rethrows", "try", "catch", "defer", "in", "where", "as", "is", "nil", "true", "false", "self", "Self", "super", "init", "deinit", "static", "final", "private", "public", "internal", "fileprivate", "open", "lazy", "weak", "unowned", "mutating", "override", "required", "convenience", "associatedtype", "typealias", "some", "any", "async", "await", "actor"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\""]
        ))

        register(["js", "jsx", "javascript", "ts", "tsx", "typescript"], LanguageSpec(
            keywords: ["var", "let", "const", "function", "class", "extends", "return", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "new", "delete", "typeof", "instanceof", "in", "of", "this", "null", "undefined", "true", "false", "import", "export", "from", "as", "async", "await", "yield", "try", "catch", "finally", "throw", "void", "static", "get", "set", "interface", "type", "enum", "implements", "declare", "readonly", "namespace", "abstract", "satisfies", "keyof"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\"", "'", "`"]
        ))

        register(["py", "python", "python3"], LanguageSpec(
            keywords: ["def", "class", "return", "if", "elif", "else", "for", "while", "break", "continue", "pass", "import", "from", "as", "with", "lambda", "yield", "global", "nonlocal", "try", "except", "finally", "raise", "assert", "del", "in", "is", "not", "and", "or", "None", "True", "False", "async", "await", "match", "case", "self"],
            lineComments: ["#"],
            blockComment: nil,
            stringDelimiters: ["\"", "'"]
        ))

        register(["go", "golang"], LanguageSpec(
            keywords: ["func", "package", "import", "var", "const", "type", "struct", "interface", "map", "chan", "if", "else", "for", "range", "switch", "case", "default", "break", "continue", "return", "go", "defer", "select", "fallthrough", "nil", "true", "false", "make", "new", "len", "cap", "append", "copy", "goto"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\"", "'", "`"]
        ))

        register(["rs", "rust"], LanguageSpec(
            keywords: ["fn", "let", "mut", "const", "static", "struct", "enum", "trait", "impl", "for", "in", "if", "else", "while", "loop", "match", "return", "break", "continue", "pub", "use", "mod", "crate", "self", "Self", "super", "where", "as", "ref", "move", "dyn", "unsafe", "async", "await", "true", "false", "None", "Some", "Ok", "Err", "type"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\""]
        ))

        register(["c", "cpp", "c++", "cc", "h", "hpp", "objc", "objective-c"], LanguageSpec(
            keywords: ["int", "char", "float", "double", "void", "long", "short", "unsigned", "signed", "struct", "union", "enum", "typedef", "const", "static", "extern", "inline", "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "sizeof", "goto", "volatile", "auto", "bool", "true", "false", "class", "public", "private", "protected", "virtual", "override", "template", "typename", "namespace", "using", "new", "delete", "this", "nullptr", "try", "catch", "throw", "NULL"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\"", "'"]
        ))

        register(["java", "kotlin", "kt"], LanguageSpec(
            keywords: ["abstract", "assert", "boolean", "byte", "case", "catch", "char", "class", "const", "continue", "default", "do", "double", "else", "enum", "extends", "final", "finally", "float", "for", "if", "implements", "import", "instanceof", "int", "interface", "long", "native", "new", "package", "private", "protected", "public", "return", "short", "static", "super", "switch", "synchronized", "this", "throw", "throws", "transient", "try", "void", "volatile", "while", "true", "false", "null", "var", "record", "fun", "val", "when", "object", "data", "sealed", "companion", "suspend"],
            lineComments: ["//"],
            blockComment: ("/*", "*/"),
            stringDelimiters: ["\"", "'"]
        ))

        register(["json", "jsonc"], LanguageSpec(
            keywords: ["true", "false", "null"],
            lineComments: ["//"],
            blockComment: nil,
            stringDelimiters: ["\""]
        ))

        register(["sh", "bash", "zsh", "shell", "console"], LanguageSpec(
            keywords: ["if", "then", "else", "elif", "fi", "for", "while", "do", "done", "case", "esac", "function", "in", "local", "export", "return", "echo", "exit", "set", "readonly", "shift", "until", "select", "declare", "source"],
            lineComments: ["#"],
            blockComment: nil,
            stringDelimiters: ["\"", "'"]
        ))

        register(["yaml", "yml"], LanguageSpec(
            keywords: ["true", "false", "null", "yes", "no"],
            lineComments: ["#"],
            blockComment: nil,
            stringDelimiters: ["\"", "'"]
        ))

        return specs
    }()

    /// Returns nil when the language is unknown so callers can fall back to plain rendering.
    static func highlight(_ code: String, language: String, attributes: [NSAttributedString.Key: Any], palette: ReaderPalette) -> NSAttributedString? {
        guard !language.isEmpty, let spec = specs[language] else { return nil }

        let output = NSMutableAttributedString()
        let chars = Array(code)
        var index = 0
        var plainStart = 0

        func flushPlain(upTo end: Int) {
            guard end > plainStart else { return }
            output.append(NSAttributedString(string: String(chars[plainStart..<end]), attributes: attributes))
        }

        func appendToken(_ range: Range<Int>, color: NSColor) {
            var tokenAttributes = attributes
            tokenAttributes[.foregroundColor] = color
            output.append(NSAttributedString(string: String(chars[range]), attributes: tokenAttributes))
        }

        while index < chars.count {
            if spec.lineComments.contains(where: { matches(chars, at: index, token: $0) }) {
                flushPlain(upTo: index)
                var end = index
                while end < chars.count, chars[end] != "\n" {
                    end += 1
                }
                appendToken(index..<end, color: palette.codeComment)
                index = end
                plainStart = index
                continue
            }

            if let block = spec.blockComment, matches(chars, at: index, token: block.start) {
                flushPlain(upTo: index)
                var end = index + block.start.count
                while end < chars.count, !matches(chars, at: end, token: block.end) {
                    end += 1
                }
                end = min(chars.count, end + block.end.count)
                appendToken(index..<end, color: palette.codeComment)
                index = end
                plainStart = index
                continue
            }

            if spec.stringDelimiters.contains(chars[index]) {
                let quote = chars[index]
                flushPlain(upTo: index)
                var end = index + 1
                while end < chars.count, chars[end] != quote, chars[end] != "\n" {
                    end += chars[end] == "\\" ? 2 : 1
                }
                if end < chars.count, chars[end] == quote {
                    end += 1
                }
                end = min(end, chars.count)
                appendToken(index..<end, color: palette.codeString)
                index = end
                plainStart = index
                continue
            }

            if chars[index].isNumber, index == 0 || !isWordCharacter(chars[index - 1]) {
                flushPlain(upTo: index)
                var end = index
                while end < chars.count, chars[end].isHexDigit || chars[end] == "." || chars[end] == "x" || chars[end] == "X" || chars[end] == "_" {
                    end += 1
                }
                appendToken(index..<end, color: palette.codeNumber)
                index = end
                plainStart = index
                continue
            }

            if isWordStart(chars[index]) {
                var end = index
                while end < chars.count, isWordCharacter(chars[end]) {
                    end += 1
                }
                if spec.keywords.contains(String(chars[index..<end])) {
                    flushPlain(upTo: index)
                    appendToken(index..<end, color: palette.codeKeyword)
                    plainStart = end
                }
                index = end
                continue
            }

            index += 1
        }

        flushPlain(upTo: chars.count)
        return output
    }

    private static func matches(_ chars: [Character], at index: Int, token: String) -> Bool {
        let tokenChars = Array(token)
        guard index + tokenChars.count <= chars.count else { return false }
        for offset in 0..<tokenChars.count where chars[index + offset] != tokenChars[offset] {
            return false
        }
        return true
    }

    private static func isWordStart(_ character: Character) -> Bool {
        character.isLetter || character == "_"
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
