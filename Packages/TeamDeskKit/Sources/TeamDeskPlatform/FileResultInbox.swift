import Foundation
import TeamDeskCore

public actor FileResultInbox: ResultReceiving {
    /// Chờ file ngừng thay đổi, vì agent có thể ghi làm nhiều lần.
    private let settleTime: TimeInterval
    private let maximumBytes = 1_000_000

    public init(settleTime: TimeInterval = 2) {
        self.settleTime = settleTime
    }

    public func result(stageID: String, root: URL, after date: Date) -> ReceivedResult? {
        let url = root.appending(path: ResultFile.relativePath(stageID: stageID))
        // attributesOfItem không đi theo symlink, nên chỉ nhận file thật.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= maximumBytes,
              let modified = attributes[.modificationDate] as? Date,
              modified > date, Date.now.timeIntervalSince(modified) >= settleTime,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : ReceivedResult(text: trimmed, modified: modified)
    }
}
