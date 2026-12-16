import Foundation
import UniformTypeIdentifiers

enum ImageDropHandler {
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif", "ico", "avif", "heic", "heif",
    ]

    struct PreparedImage: Equatable {
        let alt: String
        let markdownPath: String
    }

    static func isImage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if imageExtensions.contains(ext) { return true }
        if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType {
            return type.conforms(to: .image)
        }
        return false
    }

    /// Copies dropped images into `<document dir>/assets/` (unless they already live inside
    /// the document directory) and returns Markdown-ready paths. Untitled documents use
    /// absolute paths.
    static func prepare(urls: [URL], documentURL: URL?) -> [PreparedImage] {
        let images = urls.filter { $0.isFileURL && isImage($0) }
        guard !images.isEmpty else { return [] }
        let docDir = documentURL?.deletingLastPathComponent().standardizedFileURL

        return images.map { source in
            let src = source.standardizedFileURL
            let alt = escapeAlt(src.deletingPathExtension().lastPathComponent)
            guard let docDir else {
                return PreparedImage(alt: alt, markdownPath: escapePath(src.path))
            }

            let dirPath = docDir.path.hasSuffix("/") ? docDir.path : docDir.path + "/"
            if src.path.hasPrefix(dirPath) {
                let relative = String(src.path.dropFirst(dirPath.count))
                return PreparedImage(alt: alt, markdownPath: escapePath(relative))
            }

            let assetsDir = docDir.appendingPathComponent("assets", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
                let destination = uniqueDestination(in: assetsDir, for: src)
                try FileManager.default.copyItem(at: src, to: destination)
                let relative = "assets/" + destination.lastPathComponent
                return PreparedImage(alt: alt, markdownPath: escapePath(relative))
            } catch {
                return PreparedImage(alt: alt, markdownPath: escapePath(src.path))
            }
        }
    }

    /// Writes clipboard image data to a temporary PNG that can be fed through the same
    /// image insertion pipeline as dropped files.
    static func writePastedImage(pngData: Data) -> URL? {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("MyMdApp/Pasted", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let base = "pasted-\(formatter.string(from: Date())).png"
            let destination = uniqueDestination(in: dir, for: dir.appendingPathComponent(base))
            try pngData.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    private static func uniqueDestination(in dir: URL, for source: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = dir.appendingPathComponent(source.lastPathComponent)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base)-\(counter)" : "\(base)-\(counter).\(ext)"
            candidate = dir.appendingPathComponent(name)
            counter += 1
        }
        return candidate
    }

    static func escapeAlt(_ name: String) -> String {
        var result = name.replacingOccurrences(of: "\\", with: "")
        result = result.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
        result = result.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "image" : trimmed
    }

    /// Percent-encodes each path component so the result can be placed in a Markdown
    /// link destination without spaces, parentheses or hashes breaking the syntax.
    static func escapePath(_ path: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return path.split(separator: "/", omittingEmptySubsequences: false).map { component -> String in
            let value = String(component)
            return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        }.joined(separator: "/")
    }

    /// Returns the location and text for inserting `markdown` as a standalone block at
    /// `index`, adding blank lines around it when it would otherwise merge with surrounding
    /// paragraph text.
    static func standaloneInsertion(text: NSString, index: Int, markdown: String) -> (location: Int, text: String) {
        let length = text.length
        let location = max(0, min(index, length))
        let atLineStart = location == 0 || text.character(at: location - 1) == 10
        let atLineEnd = location == length || text.character(at: location) == 10

        let previousLineHasContent: Bool = {
            guard atLineStart, location > 0 else { return false }
            var cursor = location - 2
            while cursor >= 0 {
                if text.character(at: cursor) == 10 { return false }
                cursor -= 1
            }
            return true
        }()

        let nextLineHasContent: Bool = {
            guard atLineEnd, location < length else { return false }
            var cursor = location + 1
            while cursor < length {
                if text.character(at: cursor) == 10 { return false }
                cursor += 1
            }
            return true
        }()

        var prefix = ""
        var suffix = ""
        if atLineStart, atLineEnd {
            if previousLineHasContent { prefix = "\n" }
            if nextLineHasContent { suffix = "\n" }
        } else if atLineStart {
            if previousLineHasContent { prefix = "\n" }
            suffix = "\n\n"
        } else if atLineEnd {
            prefix = "\n\n"
        } else {
            prefix = "\n\n"
            suffix = "\n\n"
        }
        return (location, prefix + markdown + suffix)
    }
}
