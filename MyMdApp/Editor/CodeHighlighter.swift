import AppKit
import Foundation

enum CodeHighlighter {
    struct Span {
        let range: NSRange
        let color: NSColor
    }

    private struct Profile {
        var keywords: Set<String> = []
        var lineComment: String?
        var blockComment = false
        var caseInsensitive = false
        var quotes: Set<unichar> = [34, 39]
        var annotations = false
        var keyBeforeColon = false
        var markup = false
        var diff = false
    }

    static let availableLanguages: [String] = [
        "markdown", "plaintext", "swift", "javascript", "typescript", "python", "bash", "json", "yaml", "html", "css", "sql", "rust", "go", "java", "kotlin", "c", "cpp", "csharp", "ruby", "php", "dart", "xml", "toml", "mermaid", "diff", "dockerfile",
    ]

    static func displayName(for language: String) -> String {
        switch language.lowercased() {
        case "markdown": return "Markdown"
        case "plaintext": return "Plain Text"
        case "javascript": return "JavaScript"
        case "typescript": return "TypeScript"
        case "python": return "Python"
        case "bash": return "Bash"
        case "json": return "JSON"
        case "yaml": return "YAML"
        case "html": return "HTML"
        case "css": return "CSS"
        case "sql": return "SQL"
        case "rust": return "Rust"
        case "go": return "Go"
        case "java": return "Java"
        case "kotlin": return "Kotlin"
        case "c": return "C"
        case "cpp": return "C++"
        case "csharp": return "C#"
        case "ruby": return "Ruby"
        case "php": return "PHP"
        case "dart": return "Dart"
        case "xml": return "XML"
        case "toml": return "TOML"
        case "mermaid": return "Mermaid"
        case "diff": return "Diff"
        case "dockerfile": return "Dockerfile"
        default: return language.capitalized
        }
    }

    static func spans(for line: NSString, language: String, palette: Palette) -> [Span] {
        let lang = normalized(language)
        guard !lang.isEmpty, lang != "plaintext", lang != "text", lang != "txt" else { return [] }
        let profile = profile(for: lang)
        if profile.diff { return diffSpans(for: line, palette: palette) }
        if profile.markup { return markupSpans(for: line, palette: palette) }

        let length = line.length
        guard length > 0 else { return [] }
        var chars = [unichar](repeating: 0, count: length)
        line.getCharacters(&chars, range: NSRange(location: 0, length: length))

        var spans: [Span] = []
        var i = 0

        func isLetter(_ c: unichar) -> Bool {
            (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36 || c > 127
        }
        func isDigit(_ c: unichar) -> Bool { c >= 48 && c <= 57 }
        func isIdentifier(_ c: unichar) -> Bool { isLetter(c) || isDigit(c) }
        func matches(_ token: String, at index: Int) -> Bool {
            let tokenChars = Array(token.utf16)
            guard index + tokenChars.count <= length else { return false }
            for offset in 0..<tokenChars.count where chars[index + offset] != tokenChars[offset] { return false }
            return true
        }

        while i < length {
            let c = chars[i]

            if let comment = profile.lineComment, matches(comment, at: i) {
                spans.append(Span(range: NSRange(location: i, length: length - i), color: palette.syntaxComment))
                break
            }

            if profile.blockComment, c == 47, i + 1 < length, chars[i + 1] == 42 {
                var end = i + 2
                while end + 1 < length {
                    if chars[end] == 42, chars[end + 1] == 47 {
                        end += 2
                        break
                    }
                    end += 1
                }
                if end + 1 >= length { end = length }
                spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxComment))
                i = end
                continue
            }

            if profile.quotes.contains(c) {
                let quote = c
                var end = i + 1
                while end < length {
                    if chars[end] == 92 {
                        end += 2
                        continue
                    }
                    if chars[end] == quote {
                        end += 1
                        break
                    }
                    end += 1
                }
                end = min(end, length)
                spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxString))
                i = end
                continue
            }

            if isDigit(c) {
                var end = i + 1
                while end < length {
                    let next = chars[end]
                    if isDigit(next) || (next >= 65 && next <= 70) || (next >= 97 && next <= 102) || next == 120 || next == 88 || next == 46 || next == 95 {
                        end += 1
                    } else {
                        break
                    }
                }
                spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxNumber))
                i = end
                continue
            }

            if profile.annotations, c == 64 {
                var end = i + 1
                while end < length, isIdentifier(chars[end]) { end += 1 }
                if end > i + 1 {
                    spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxAttribute))
                }
                i = end
                continue
            }

            if isLetter(c) {
                var end = i + 1
                while end < length, isIdentifier(chars[end]) { end += 1 }
                let word = String(decoding: chars[i..<end], as: UTF16.self)
                let lookup = profile.caseInsensitive ? word.lowercased() : word
                let keywordSet = profile.caseInsensitive ? Set(profile.keywords.map { $0.lowercased() }) : profile.keywords

                var nextNonSpace = end
                while nextNonSpace < length, chars[nextNonSpace] == 32 || chars[nextNonSpace] == 9 { nextNonSpace += 1 }

                if keywordSet.contains(lookup) {
                    spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxKeyword))
                } else if profile.keyBeforeColon, nextNonSpace < length, chars[nextNonSpace] == 58 {
                    spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxAttribute))
                } else if nextNonSpace < length, chars[nextNonSpace] == 40 {
                    spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxFunction))
                }
                i = end
                continue
            }

            i += 1
        }

        return spans
    }

    private static func normalized(_ language: String) -> String {
        let lang = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lang {
        case "js", "jsx": return "javascript"
        case "ts", "tsx": return "typescript"
        case "py": return "python"
        case "sh", "shell", "zsh", "console", "shellscript": return "bash"
        case "yml": return "yaml"
        case "htm", "svg", "xhtml": return "html"
        case "scss", "less": return "css"
        case "rs": return "rust"
        case "golang": return "go"
        case "kt", "kts": return "kotlin"
        case "h", "m", "mm", "objc", "objective-c": return "c"
        case "c++", "cc", "cxx", "hpp": return "cpp"
        case "cs", "c#": return "csharp"
        case "rb": return "ruby"
        case "md", "mdx": return "markdown"
        case "docker", "dockerfile": return "dockerfile"
        case "text", "txt", "plain", "plaintext", "": return "plaintext"
        default: return lang
        }
    }

    private static func profile(for lang: String) -> Profile {
        var p = Profile()
        switch lang {
        case "swift":
            p.keywords = ["func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol", "extension", "import", "for", "while", "repeat", "switch", "case", "default", "break", "continue", "init", "deinit", "self", "Self", "nil", "true", "false", "try", "catch", "throw", "throws", "rethrows", "async", "await", "public", "private", "internal", "fileprivate", "open", "static", "final", "override", "weak", "unowned", "in", "where", "as", "is", "some", "any", "typealias", "associatedtype", "mutating", "lazy", "get", "set", "willSet", "didSet", "defer", "do", "subscript", "operator", "inout", "nonisolated", "actor", "macro", "package", "consuming", "borrowing"]
            p.lineComment = "//"
            p.blockComment = true
            p.annotations = true
        case "javascript", "typescript":
            p.keywords = ["function", "const", "let", "var", "if", "else", "return", "for", "while", "do", "switch", "case", "default", "break", "continue", "class", "extends", "new", "import", "export", "from", "as", "try", "catch", "finally", "throw", "async", "await", "yield", "typeof", "instanceof", "in", "of", "this", "super", "null", "undefined", "true", "false", "interface", "type", "enum", "namespace", "declare", "public", "private", "protected", "readonly", "static", "implements", "keyof", "void", "never", "unknown", "any", "string", "number", "boolean", "delete", "get", "set", "abstract"]
            p.lineComment = "//"
            p.blockComment = true
            p.quotes = [34, 39, 96]
        case "python":
            p.keywords = ["def", "class", "import", "from", "as", "if", "elif", "else", "for", "while", "return", "yield", "try", "except", "finally", "raise", "with", "lambda", "pass", "break", "continue", "and", "or", "not", "in", "is", "None", "True", "False", "async", "await", "global", "nonlocal", "assert", "del", "match", "case"]
            p.lineComment = "#"
            p.annotations = true
        case "rust":
            p.keywords = ["fn", "let", "mut", "const", "static", "if", "else", "match", "for", "while", "loop", "return", "break", "continue", "struct", "enum", "trait", "impl", "pub", "use", "mod", "crate", "super", "self", "Self", "where", "as", "in", "ref", "move", "async", "await", "unsafe", "extern", "dyn", "type", "true", "false", "Some", "None", "Ok", "Err", "Box", "Vec", "String", "Option", "Result"]
            p.lineComment = "//"
            p.blockComment = true
            p.quotes = [34]
            p.annotations = true
        case "go":
            p.keywords = ["package", "import", "func", "var", "const", "type", "struct", "interface", "if", "else", "for", "range", "switch", "case", "default", "break", "continue", "return", "go", "defer", "chan", "select", "map", "make", "new", "nil", "true", "false", "iota", "fallthrough", "goto"]
            p.lineComment = "//"
            p.blockComment = true
            p.quotes = [34, 39, 96]
        case "c", "cpp", "csharp", "java", "kotlin", "dart":
            p.keywords = ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "return", "class", "struct", "enum", "interface", "extends", "implements", "public", "private", "protected", "static", "final", "const", "let", "var", "val", "new", "this", "super", "null", "true", "false", "void", "int", "long", "float", "double", "bool", "boolean", "char", "string", "String", "func", "function", "fn", "import", "package", "namespace", "using", "try", "catch", "finally", "throw", "throws", "async", "await", "virtual", "override", "abstract", "sealed", "fun", "when", "data", "object", "companion", "init", "def", "typealias", "in", "is", "as", "out", "ref", "readonly", "unsigned", "signed", "sizeof", "typedef", "include", "define", "auto", "lateinit", "suspend", "open", "internal", "inline", "operator", "mutable", "dynamic"]
            p.lineComment = "//"
            p.blockComment = true
            p.annotations = true
        case "bash":
            p.keywords = ["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "case", "esac", "function", "echo", "export", "local", "return", "exit", "cd", "source", "set", "unset", "readonly", "true", "false", "select", "until", "time"]
            p.lineComment = "#"
            p.quotes = [34, 39, 96]
        case "json":
            p.keywords = ["true", "false", "null"]
            p.quotes = [34]
        case "yaml", "toml":
            p.keywords = ["true", "false", "null", "yes", "no", "on", "off", "~"]
            p.lineComment = "#"
            p.keyBeforeColon = true
        case "css":
            p.lineComment = "//"
            p.blockComment = true
            p.keyBeforeColon = true
        case "sql":
            p.keywords = ["select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table", "alter", "drop", "index", "join", "inner", "left", "right", "outer", "on", "as", "and", "or", "not", "null", "is", "in", "like", "between", "order", "by", "group", "having", "limit", "offset", "distinct", "union", "all", "case", "when", "then", "else", "end", "primary", "key", "foreign", "references", "unique", "default", "if", "exists", "true", "false"]
            p.lineComment = "--"
            p.blockComment = true
            p.caseInsensitive = true
            p.quotes = [34, 39, 96]
        case "ruby":
            p.keywords = ["def", "end", "class", "module", "if", "elsif", "else", "unless", "while", "until", "for", "in", "do", "return", "yield", "begin", "rescue", "ensure", "raise", "require", "require_relative", "include", "extend", "attr_accessor", "attr_reader", "nil", "true", "false", "self", "super", "then", "when", "case", "and", "or", "not", "lambda", "proc"]
            p.lineComment = "#"
        case "php":
            p.keywords = ["function", "class", "interface", "trait", "extends", "implements", "public", "private", "protected", "static", "final", "abstract", "const", "var", "if", "else", "elseif", "for", "foreach", "while", "do", "switch", "case", "default", "break", "continue", "return", "echo", "print", "new", "use", "namespace", "require", "require_once", "include", "include_once", "try", "catch", "finally", "throw", "null", "true", "false", "array", "fn", "match", "as", "instanceof", "and", "or", "not"]
            p.lineComment = "//"
            p.blockComment = true
        case "mermaid":
            p.keywords = ["graph", "flowchart", "sequenceDiagram", "classDiagram", "stateDiagram", "stateDiagram-v2", "gantt", "pie", "erDiagram", "journey", "subgraph", "end", "participant", "actor", "loop", "alt", "else", "opt", "note", "Note", "direction", "click", "style", "classDef", "linkStyle", "TB", "TD", "BT", "RL", "LR"]
            p.lineComment = "%%"
        case "dockerfile":
            p.keywords = ["FROM", "RUN", "CMD", "LABEL", "MAINTAINER", "EXPOSE", "ENV", "ADD", "COPY", "ENTRYPOINT", "VOLUME", "USER", "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "AS"]
            p.lineComment = "#"
            p.caseInsensitive = true
        case "html", "xml":
            p.markup = true
        case "diff":
            p.diff = true
        default:
            break
        }
        return p
    }

    private static func diffSpans(for line: NSString, palette: Palette) -> [Span] {
        let length = line.length
        guard length > 0 else { return [] }
        let first = line.character(at: 0)
        let color: NSColor?
        if first == 43 { color = palette.syntaxString }
        else if first == 45 { color = palette.syntaxTag }
        else if first == 64 { color = palette.syntaxMeta }
        else { color = nil }
        guard let color else { return [] }
        return [Span(range: NSRange(location: 0, length: length), color: color)]
    }

    private static func markupSpans(for line: NSString, palette: Palette) -> [Span] {
        let length = line.length
        guard length > 0 else { return [] }
        var chars = [unichar](repeating: 0, count: length)
        line.getCharacters(&chars, range: NSRange(location: 0, length: length))
        var spans: [Span] = []
        var i = 0
        while i < length {
            if chars[i] == 60 { // <
                if i + 3 < length, chars[i + 1] == 33, chars[i + 2] == 45, chars[i + 3] == 45 {
                    var end = i + 4
                    while end + 2 < length {
                        if chars[end] == 45, chars[end + 1] == 45, chars[end + 2] == 62 {
                            end += 3
                            break
                        }
                        end += 1
                    }
                    if end + 2 >= length { end = length }
                    spans.append(Span(range: NSRange(location: i, length: end - i), color: palette.syntaxComment))
                    i = end
                    continue
                }
                var j = i + 1
                if j < length, chars[j] == 47 || chars[j] == 33 || chars[j] == 63 { j += 1 }
                let tagStart = j
                while j < length {
                    let c = chars[j]
                    if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 58 || c == 45 || c == 95 || c == 46 {
                        j += 1
                    } else {
                        break
                    }
                }
                if j > tagStart {
                    spans.append(Span(range: NSRange(location: tagStart, length: j - tagStart), color: palette.syntaxTag))
                }
                while j < length, chars[j] != 62 {
                    let c = chars[j]
                    if c == 34 || c == 39 {
                        var end = j + 1
                        while end < length, chars[end] != c { end += 1 }
                        if end < length { end += 1 }
                        spans.append(Span(range: NSRange(location: j, length: end - j), color: palette.syntaxString))
                        j = end
                    } else if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 58 || c == 45 || c == 95 {
                        var end = j + 1
                        while end < length {
                            let n = chars[end]
                            if (n >= 65 && n <= 90) || (n >= 97 && n <= 122) || (n >= 48 && n <= 57) || n == 58 || n == 45 || n == 95 { end += 1 } else { break }
                        }
                        var look = end
                        while look < length, chars[look] == 32 { look += 1 }
                        if look < length, chars[look] == 61 {
                            spans.append(Span(range: NSRange(location: j, length: end - j), color: palette.syntaxAttribute))
                        }
                        j = end
                    } else {
                        j += 1
                    }
                }
                i = j + 1
                continue
            }
            i += 1
        }
        return spans
    }
}
