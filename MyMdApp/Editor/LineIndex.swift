import Foundation

struct LineIndex {
    private(set) var lineStarts: [Int] = [0]
    private(set) var utf16Length: Int = 0

    init() {}

    init(text: String) {
        rebuild(text as NSString)
    }

    mutating func rebuild(_ text: String) {
        rebuild(text as NSString)
    }

    mutating func rebuild(_ ns: NSString) {
        let length = ns.length
        utf16Length = length
        lineStarts.removeAll(keepingCapacity: true)
        lineStarts.append(0)
        guard length > 0 else { return }

        var buffer = [unichar](repeating: 0, count: length)
        ns.getCharacters(&buffer, range: NSRange(location: 0, length: length))
        buffer.withUnsafeBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return }
            for index in 0..<length where base[index] == 10 {
                lineStarts.append(index + 1)
            }
        }
    }

    var lineCount: Int { lineStarts.count }

    func lineNumber(forCharacter characterIndex: Int) -> Int {
        let index = max(0, min(characterIndex, utf16Length))
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= index {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    func lineRange(_ line: Int) -> Range<Int> {
        let clamped = max(0, min(line, lineStarts.count - 1))
        let start = lineStarts[clamped]
        let end: Int
        if clamped + 1 < lineStarts.count {
            end = max(start, lineStarts[clamped + 1] - 1)
        } else {
            end = max(start, utf16Length)
        }
        return start..<end
    }

    func fractionalLine(forCharacter characterIndex: Int) -> Double {
        let index = max(0, min(characterIndex, utf16Length))
        let line = lineNumber(forCharacter: index)
        let range = lineRange(line)
        let length = max(1, range.count)
        let fraction = Double(max(0, min(index - range.lowerBound, length))) / Double(length)
        return Double(line) + (line + 1 < lineStarts.count ? fraction : 0)
    }

    func characterOffset(forFractionalLine line: Double) -> Int {
        let maxLine = max(0, lineStarts.count - 1)
        let clamped = max(0, min(line, Double(maxLine)))
        let whole = Int(floor(clamped))
        let fraction = clamped - Double(whole)
        let range = lineRange(whole)
        let offset = range.lowerBound + Int(round(Double(range.count) * fraction))
        return max(0, min(offset, utf16Length))
    }
}
