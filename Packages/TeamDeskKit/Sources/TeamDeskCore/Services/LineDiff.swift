import Foundation

public enum LineDiff {
    /// Vượt ngưỡng này thì hiển thị cả đoạn như xóa rồi thêm, tránh tốn bộ nhớ.
    static let maximumComparedLines = 3_000

    public static func compute(old: Data, new: Data, context: Int = 3) -> [DiffLine] {
        let old = lines(in: old), new = lines(in: new)

        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }

        let oldMiddle = Array(old[prefix..<(old.count - suffix)])
        let newMiddle = Array(new[prefix..<(new.count - suffix)])
        var removed = Set(oldMiddle.indices), inserted = Set(newMiddle.indices)
        if oldMiddle.count + newMiddle.count <= maximumComparedLines {
            let difference = newMiddle.difference(from: oldMiddle)
            removed = []
            inserted = []
            for change in difference {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
        }

        var entries: [DiffLine] = []
        func append(_ kind: DiffLine.Kind, _ text: String, _ oldNumber: Int?, _ newNumber: Int?) {
            entries.append(DiffLine(id: entries.count, kind: kind, text: text, oldNumber: oldNumber, newNumber: newNumber))
        }
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removed.contains(i - prefix) {
                append(.removed, old[i], i + 1, nil)
                i += 1
            } else if j < new.count, inserted.contains(j - prefix) {
                append(.added, new[j], nil, j + 1)
                j += 1
            } else {
                append(.context, new[j], i + 1, j + 1)
                i += 1
                j += 1
            }
        }
        return collapse(entries, context: context)
    }

    /// Đọc diff dạng unified (`@@ -1,3 +1,4 @@`).
    public static func parse(unified diff: String) -> [DiffLine] {
        var result: [DiffLine] = []
        var old = 0, new = 0
        for line in lines(in: Data(diff.utf8)) where !line.hasPrefix("\\") {
            if let match = line.firstMatch(of: /^@@ -(\d+)(?:,\d+)? \+(\d+)/) {
                old = Int(match.1) ?? 0
                new = Int(match.2) ?? 0
                result.append(DiffLine(id: result.count, kind: .gap, text: "Dòng \(new)", oldNumber: nil, newNumber: nil))
                continue
            }
            let text = String(line.dropFirst())
            switch line.first {
            case "+":
                result.append(DiffLine(id: result.count, kind: .added, text: text, oldNumber: nil, newNumber: new))
                new += 1
            case "-":
                result.append(DiffLine(id: result.count, kind: .removed, text: text, oldNumber: old, newNumber: nil))
                old += 1
            default:
                result.append(DiffLine(id: result.count, kind: .context, text: text, oldNumber: old, newNumber: new))
                old += 1
                new += 1
            }
        }
        return result
    }

    /// Đánh lại id sau khi ghép nhiều diff.
    public static func renumbered(_ lines: [DiffLine]) -> [DiffLine] {
        lines.enumerated().map { DiffLine(id: $0, kind: $1.kind, text: $1.text, oldNumber: $1.oldNumber, newNumber: $1.newNumber) }
    }

    /// Tách theo byte vì Swift coi "\r\n" là một ký tự.
    static func lines(in data: Data) -> [String] {
        var parts = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        if parts.last?.isEmpty == true { parts.removeLast() }
        return parts.map { String(decoding: $0, as: UTF8.self) }
    }

    /// Chỉ giữ dòng thay đổi và vài dòng xung quanh. Rỗng khi không có dòng nào đổi.
    private static func collapse(_ entries: [DiffLine], context: Int) -> [DiffLine] {
        let changed = entries.filter { $0.kind != .context }.map(\.id)
        guard !changed.isEmpty else { return [] }
        var keep = [Bool](repeating: false, count: entries.count)
        var next = 0 // Các khoảng cần giữ tăng dần nên mỗi dòng chỉ xét một lần.
        for id in changed {
            let end = min(entries.count - 1, id + context)
            next = max(next, id - context)
            while next <= end {
                keep[next] = true
                next += 1
            }
        }

        var result: [DiffLine] = []
        var hidden = 0
        func flushGap(before id: Int) {
            guard hidden > 0 else { return }
            result.append(DiffLine(id: id - 1, kind: .gap, text: "\(hidden) dòng không đổi", oldNumber: nil, newNumber: nil))
            hidden = 0
        }
        for entry in entries {
            if keep[entry.id] {
                flushGap(before: entry.id)
                result.append(entry)
            } else {
                hidden += 1
            }
        }
        flushGap(before: entries.count)
        return result
    }
}
