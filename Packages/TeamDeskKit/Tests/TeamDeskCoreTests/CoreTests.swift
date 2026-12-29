import Foundation
import Testing
@testable import TeamDeskCore

private func stage(_ id: String, agent: String = "claude", prompt: String = "", response: String = "", done: Bool = false) -> HandoffStage {
    HandoffStage(id: id, title: id, detail: "", agentID: agent, promptTemplate: prompt, response: response, isDone: done)
}

@Suite struct WorkflowStateTests {
    @Test func completingMovesToNextStageNotFirstUnfinished() throws {
        var state = try WorkflowState(stages: [stage("a"), stage("b"), stage("c")], activeStageID: "b")
        state.toggleActiveStageDone()
        #expect(state.activeStageID == "c")
        state.toggleActiveStageDone()
        #expect(state.activeStageID == "a")
    }

    @Test func reopeningStaysOnStage() throws {
        var state = try WorkflowState(stages: [stage("a", done: true), stage("b")])
        state.toggleActiveStageDone()
        #expect(state.activeStageID == "a")
        #expect(state.completedCount == 0)
    }

    @Test func invalidActiveStageFallsBackToFirst() throws {
        #expect(try WorkflowState(stages: [stage("a")], activeStageID: "gone").activeStageID == "a")
    }

    @Test func rejectsInvalidStages() {
        #expect(throws: WorkflowState.ValidationError.self) { try WorkflowState(stages: []) }
        #expect(throws: WorkflowState.ValidationError.self) { try WorkflowState(stages: [stage("a"), stage("a")]) }
    }

    @Test func standardWorkflowUsesKnownAgents() {
        for stage in WorkflowState.standard.stages {
            #expect(AgentCatalog.standard.agent(id: stage.agentID) != nil)
        }
    }
}

@Suite struct PromptRendererTests {
    let renderer = PromptRenderer(catalog: .standard)

    @Test func placeholdersInsideResponsesAreNotExpanded() throws {
        let state = try WorkflowState(stages: [
            stage("a", response: "dùng {{b}} và $1 \\0"), stage("b", response: "BÍ MẬT"), stage("c", prompt: "A: {{a}} | {{b}} | {{x}}"),
        ])
        #expect(renderer.render(state.stages[2], in: state) == "A: dùng {{b}} và $1 \\0 | BÍ MẬT | {{x}}")
    }

    @Test func agentNameFollowsAssignment() {
        var state = WorkflowState.standard
        state.updateStage("analyze") { $0.agentID = "claude" }
        let prompt = renderer.render(state.stages[2], in: state)
        #expect(prompt.contains("Phân tích từ Claude:\n\(PromptRenderer.missingResponse)"))
        #expect(!prompt.contains("Antigravity"))
    }

    @Test func reportsUniqueMissingResponseStagesButSkipsAgentVariables() throws {
        let stages = [stage("done", response: "đã xong"), stage("empty", prompt: "", response: ""), stage("target", prompt: "{{done}} {{empty}} {{empty}} {{empty.agent}} {{unknown}}")]
        let missing = PromptRenderer.missingResponses(in: stages[2].promptTemplate, stages: stages)
        #expect(missing.map(\.id) == ["empty"])
        #expect(PromptRenderer.missingResponses(in: "{{done}} {{done.agent}}", stages: stages).isEmpty)
        #expect(PromptRenderer.missingResponses(in: "không có biến", stages: stages).isEmpty)
    }
}

@Suite struct LineDiffTests {
    private func diff(_ old: String, _ new: String) -> [String] {
        LineDiff.compute(old: Data(old.utf8), new: Data(new.utf8), context: 1).map {
            switch $0.kind {
            case .added: "+\($0.text)"
            case .removed: "-\($0.text)"
            case .context: " \($0.text)"
            case .gap: "~"
            }
        }
    }

    @Test func showsOnlyNearbyContext() {
        #expect(diff("1\n2\n3\n4\n5\n", "1\n2\nX\n4\n5\n") == ["~", " 2", "-3", "+X", " 4", "~"])
    }

    @Test func handlesEmptyAndIdentical() {
        #expect(diff("", "a\nb\n") == ["+a", "+b"])
        #expect(diff("a\n", "") == ["-a"])
        #expect(diff("a\n", "a").isEmpty)
    }

    @Test func splitsCRLF() {
        #expect(LineDiff.lines(in: Data("a\r\nb\r\n".utf8)).count == 2)
    }

    @Test(arguments: [40, 1_500, 4_000]) func reconstructsBothSidesWithUniqueIDs(count: Int) {
        let old = (0..<count).map { "\($0 * 7 % 13)" }, new = (0..<count).map { "\($0 * 5 % 11)" }
        let lines = LineDiff.compute(old: Data(old.joined(separator: "\n").utf8), new: Data(new.joined(separator: "\n").utf8), context: count)
        #expect(lines.filter { $0.kind != .added }.map(\.text) == old)
        #expect(lines.filter { $0.kind != .removed }.map(\.text) == new)
        #expect(Set(lines.map(\.id)).count == lines.count)
    }
}

@Suite struct ChangeNotesTests {
    @Test func readsNotesAndMatchesPaths() {
        let notes = ChangeNotes(response: """
        Đã làm xong. - `ngoài.swift`: không tính

        ## File đã sửa
        - `Sources/A.swift`: thêm nút
          để hoàn tác
        - **`./README.md`** – cập nhật hướng dẫn
        - [B.swift](/p/B.swift): sửa lỗi

        ## Cách kiểm tra
        - `swift test`: chạy test
        """)
        let paths = ["mac-app/Sources/A.swift", "README.md", "x/B.swift", "y/B.swift", "swift test"]
        #expect(notes.note(for: paths[0], among: paths) == "thêm nút\nđể hoàn tác")
        #expect(notes.note(for: paths[1], among: paths) == "cập nhật hướng dẫn")
        #expect(notes.note(for: paths[2], among: paths) == nil) // Hai file cùng tên: không đoán.
        #expect(notes.note(for: paths[4], among: paths) == nil)
    }
}
