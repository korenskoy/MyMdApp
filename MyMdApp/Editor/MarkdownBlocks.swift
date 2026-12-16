import Foundation

struct MarkdownBlocks {
    struct Fence {
        let openLine: Int
        var closeLine: Int?
        let marker: UInt16
        let markerLength: Int
        let info: String
        let language: String
    }

    let frontmatterCloseLine: Int?
    let fences: [Fence]

    init(lineIndex: LineIndex, text: String) {
        self.init(lineIndex: lineIndex, text: text as NSString)
    }

    init(lineIndex: LineIndex, text ns: NSString) {
        let lineCount = lineIndex.lineCount
        let total = ns.length
        guard total > 0, lineCount > 0 else {
            frontmatterCloseLine = nil
            fences = []
            return
        }

        var buffer = [unichar](repeating: 0, count: total)
        ns.getCharacters(&buffer, range: NSRange(location: 0, length: total))

        func bounds(_ line: Int) -> (Int, Int) {
            let start = lineIndex.lineStarts[line]
            let end: Int
            if line + 1 < lineCount {
                end = max(start, lineIndex.lineStarts[line + 1] - 1)
            } else {
                end = max(start, total)
            }
            return (start, end)
        }

        func trimmedEquals(_ line: Int, _ target: String) -> Bool {
            let (start, end) = bounds(line)
            var left = start
            var right = end
            while left < right, buffer[left] == 32 || buffer[left] == 9 || buffer[left] == 13 { left += 1 }
            while right > left, buffer[right - 1] == 32 || buffer[right - 1] == 9 || buffer[right - 1] == 13 { right -= 1 }
            guard right - left == target.utf16.count else { return false }
            var index = 0
            for scalar in target.utf16 {
                if buffer[left + index] != scalar { return false }
                index += 1
            }
            return true
        }

        func fenceOpen(_ line: Int) -> (marker: UInt16, length: Int, info: String)? {
            let (start, end) = bounds(line)
            var i = start
            var spaces = 0
            while i < end, buffer[i] == 32, spaces < 4 { spaces += 1; i += 1 }
            guard spaces <= 3, i < end, buffer[i] == 96 || buffer[i] == 126 else { return nil }
            let marker = buffer[i]
            var count = 0
            while i < end, buffer[i] == marker { count += 1; i += 1 }
            guard count >= 3 else { return nil }
            var infoStart = i
            while infoStart < end, buffer[infoStart] == 32 || buffer[infoStart] == 9 { infoStart += 1 }
            var infoEnd = end
            while infoEnd > infoStart, buffer[infoEnd - 1] == 32 || buffer[infoEnd - 1] == 9 || buffer[infoEnd - 1] == 13 { infoEnd -= 1 }
            let info: String
            if infoEnd > infoStart, infoEnd - infoStart < 300 {
                info = String(decoding: buffer[infoStart..<infoEnd], as: UTF16.self)
            } else {
                info = ""
            }
            return (marker, count, info)
        }

        func isFenceClose(_ line: Int, marker: UInt16, minimumLength: Int) -> Bool {
            let (start, end) = bounds(line)
            var i = start
            var spaces = 0
            while i < end, buffer[i] == 32, spaces < 4 { spaces += 1; i += 1 }
            guard spaces <= 3, i < end, buffer[i] == marker else { return false }
            var count = 0
            while i < end, buffer[i] == marker { count += 1; i += 1 }
            guard count >= minimumLength else { return false }
            while i < end {
                if buffer[i] != 32, buffer[i] != 9, buffer[i] != 13 { return false }
                i += 1
            }
            return true
        }

        var fmClose: Int?
        if trimmedEquals(0, "---") {
            var line = 1
            while line < lineCount {
                if trimmedEquals(line, "---") || trimmedEquals(line, "...") {
                    fmClose = line
                    break
                }
                line += 1
            }
        }
        frontmatterCloseLine = fmClose

        var result: [Fence] = []
        var openIndex: Int?
        var scanLine = (fmClose ?? -1) + 1

        while scanLine < lineCount {
            if let index = openIndex {
                let fence = result[index]
                if isFenceClose(scanLine, marker: fence.marker, minimumLength: fence.markerLength) {
                    result[index].closeLine = scanLine
                    openIndex = nil
                }
            } else if let open = fenceOpen(scanLine) {
                let info = open.info
                let language = info.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map { String($0).lowercased() } ?? ""
                result.append(Fence(openLine: scanLine, closeLine: nil, marker: open.marker, markerLength: open.length, info: info, language: language))
                openIndex = result.count - 1
            }
            scanLine += 1
        }

        fences = result
    }

    func isFrontmatter(_ line: Int) -> Bool {
        guard let close = frontmatterCloseLine else { return false }
        return line >= 0 && line <= close
    }

    func fence(forLine line: Int) -> (fence: Fence, isOpen: Bool, isClose: Bool)? {
        guard !fences.isEmpty else { return nil }
        var low = 0
        var high = fences.count - 1
        var found = -1
        while low <= high {
            let mid = (low + high) / 2
            if fences[mid].openLine <= line {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard found >= 0 else { return nil }
        let fence = fences[found]
        if let close = fence.closeLine {
            guard line <= close else { return nil }
            return (fence, line == fence.openLine, line == close)
        }
        return (fence, line == fence.openLine, false)
    }
}
