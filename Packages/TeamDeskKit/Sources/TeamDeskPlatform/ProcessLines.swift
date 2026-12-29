import Foundation

/// Đọc phần mới được ghi thêm vào file, trả về từng dòng hoàn chỉnh.
struct LineFollower {
    private let handle: FileHandle
    private var partial = Data()

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
    }

    mutating func next() -> [Data] {
        partial.append((try? handle.readToEnd()) ?? Data())
        guard let end = partial.lastIndex(of: 0x0A) else { return [] }
        let complete = partial[...end]
        partial = Data(partial[(end + 1)...])
        return complete.split(separator: 0x0A).map { Data($0) }
    }
}

/// Ghi vào stdin của tiến trình trên hàng đợi riêng, vì prompt dài có thể làm pipe đầy và phải chờ.
final class LineWriter: Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "teamdesk.agent.stdin")

    init(_ pipe: Pipe) {
        handle = pipe.fileHandleForWriting
        // Mặc định, ghi vào tiến trình đã thoát sẽ làm sập cả app.
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func send(_ data: Data) {
        queue.async { [handle] in try? handle.write(contentsOf: data) }
    }

    func close() {
        queue.async { [handle] in try? handle.close() }
    }
}
