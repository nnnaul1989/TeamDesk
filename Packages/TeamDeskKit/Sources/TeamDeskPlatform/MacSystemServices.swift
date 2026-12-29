import AppKit
import TeamDeskCore
import UniformTypeIdentifiers

public struct MacAgentLauncher: AgentLaunching {
    public enum LaunchError: LocalizedError {
        case notInstalled(String)
        public var errorDescription: String? {
            switch self {
            case .notInstalled(let name): "Không tìm thấy app \(name) trên máy này."
            }
        }
    }

    public init() {}

    public func launch(_ agent: Agent) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.bundleIdentifier) else {
            throw LaunchError.notInstalled(agent.name)
        }
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}

public struct SystemClipboard: ClipboardWriting {
    public init() {}

    public func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

public struct MacFileOpener: FileOpening {
    public enum OpenError: LocalizedError {
        case noEditor
        public var errorDescription: String? { "Không tìm thấy app nào để mở file văn bản." }
    }

    public init() {}

    public func openFolder(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Luôn mở bằng trình soạn thảo văn bản mặc định. Mở theo loại file sẽ chạy luôn
    /// các file như `.command` mà agent vừa tạo.
    public func openInEditor(_ url: URL) async throws {
        guard let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else { throw OpenError.noEditor }
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: .init())
    }
}
