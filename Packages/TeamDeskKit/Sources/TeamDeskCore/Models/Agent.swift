/// Một app AI có thể nhận việc. Thêm agent mới: thêm một dòng vào `AgentCatalog.standard`.
public struct Agent: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let bundleIdentifier: String
    public let symbolName: String

    public init(id: String, name: String, bundleIdentifier: String, symbolName: String) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.symbolName = symbolName
    }
}

public struct AgentCatalog: Sendable {
    public let agents: [Agent]

    public init(agents: [Agent]) {
        self.agents = agents
    }

    public func agent(id: String) -> Agent? {
        agents.first { $0.id == id }
    }

    /// Tên hiển thị; trả về chính `id` nếu agent đã bị gỡ khỏi danh mục.
    public func name(for id: String) -> String {
        agent(id: id)?.name ?? id
    }

    public static let standard = AgentCatalog(agents: [
        Agent(id: "antigravity", name: "Antigravity", bundleIdentifier: "com.google.antigravity", symbolName: "sparkles"),
        Agent(id: "claude", name: "Claude", bundleIdentifier: "com.anthropic.claudefordesktop", symbolName: "bubble.left.and.bubble.right"),
        Agent(id: "codex", name: "Codex", bundleIdentifier: "com.openai.codex", symbolName: "chevron.left.forwardslash.chevron.right"),
    ])
}
