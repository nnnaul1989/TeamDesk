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

    @Test func warnsOnlyWhenPreviousResultIsUnused() throws {
        func unused(_ prompt: String, active: String = "c") throws -> String? {
            try WorkflowState(stages: [stage("a"), stage("b"), stage("c", prompt: prompt)], activeStageID: active).unusedPreviousStage?.id
        }
        #expect(try unused("không có biến") == nil) // App tự kèm.
        #expect(try unused("{{b.agent}}") == nil)
        #expect(try unused("{{a}} {{b.agent}}") == "b") // Tên app không phải kết quả.
        #expect(try unused("{{b}}") == nil)
        #expect(try unused("", active: "a") == nil) // Chặng đầu không có chặng trước.
    }

    @Test func insertedResultFollowsLaterDecisions() throws {
        let answer = "Kết quả\n## Cần bạn chọn\n### Màu?\n- [ ] Xanh\n- [ ] Đỏ"
        var state = try WorkflowState(stages: [stage("a", response: answer), stage("b", prompt: "Làm đi {{c}}"), stage("c")], activeStageID: "b")
        state.insertPreviousResult()
        #expect(state.activeStage.promptTemplate.hasPrefix("Làm đi {{c}}\n\n"))
        #expect(state.unusedPreviousStage == nil)
        let once = state
        state.insertPreviousResult()
        #expect(state == once) // Bấm lại không chèn hai lần.

        let renderer = PromptRenderer(catalog: .standard)
        for choice in ["Xanh", "Đỏ"] {
            state.updateStage("a") { $0.decide(choice, for: $0.questions[0]) }
            #expect(renderer.render(state.activeStage, in: state).contains("- Màu? → \(choice)"))
        }
    }

    @Test func insertingReplacesAnExactPastedCopyWithoutChangingThePrompt() throws {
        let answer = String(repeating: "Kết quả dài. ", count: 10)
        var state = try WorkflowState(stages: [stage("a", response: answer), stage("b", prompt: "Trước {{c}}\n\(answer)\nSau"), stage("c")], activeStageID: "b")
        let renderer = PromptRenderer(catalog: .standard)
        let before = renderer.render(state.activeStage, in: state)
        state.insertPreviousResult()
        #expect(state.activeStage.promptTemplate == "Trước {{c}}\n{{a}}\nSau")
        #expect(renderer.render(state.activeStage, in: state) == before)
    }

    private let question = "Kết quả\n## Cần bạn chọn\n### Màu?\n- [ ] Xanh\n- [ ] Đỏ"

    @Test func promptWithoutVariablesGetsLatestPreviousResult() throws {
        var state = try WorkflowState(stages: [stage("a", response: question), stage("b", prompt: "chữ dán"), stage("c", prompt: "{{a}}")], activeStageID: "b")
        let renderer = PromptRenderer(catalog: .standard)
        func prompt() -> String { renderer.render(state.activeStage, in: state) }
        for choice in ["Xanh", "Đỏ"] {
            state.updateStage("a") { $0.decide(choice, for: $0.questions[0]) }
            #expect(prompt().hasPrefix("chữ dán\n\n"))
            #expect(prompt().hasSuffix("- Màu? → \(choice)"))
        }
        #expect(state.sendsResult(of: state.stages[0], to: state.stages[1]))
        #expect(!state.sendsResult(of: state.stages[1], to: state.stages[2])) // Đã có biến thì theo ý người viết.

        // Đã dán đúng bản mới nhất thì không lặp.
        let latest = state.stages[0].handoffText
        state.updateStage("b") { $0.promptTemplate = latest }
        #expect(prompt() == latest)

        state.updateStage("b") { $0.promptTemplate = "chữ dán"; $0.omitsPreviousResult = true }
        #expect(prompt() == "chữ dán")
        #expect(state.unusedPreviousStage == nil) // Người dùng cố ý thì không cảnh báo.
        #expect(try JSONDecoder().decode(WorkflowState.self, from: JSONEncoder().encode(state)) == state)
    }

    @Test func readsStagesSavedBeforePreviousResultOption() throws {
        let old = #"{"id":"a","title":"a","detail":"","agentID":"claude","promptTemplate":"","response":"","isDone":false}"#
        #expect(try JSONDecoder().decode(HandoffStage.self, from: Data(old.utf8)).omitsPreviousResult == false)
    }

    @Test func followingUpSendsDecisionsBackToTheSameStage() throws {
        var state = try WorkflowState(
            stages: [stage("a", response: "trước", done: true), stage("b", prompt: "việc gốc", response: question, done: true), stage("c", response: "đã kiểm tra", done: true)],
            activeStageID: "b"
        )
        state.updateStage("b") { $0.decide("Đỏ", for: $0.questions[0]) }
        state.followUpOnDecisions()
        #expect(state.stages.map(\.isDone) == [true, false, false])
        #expect(state.stages[2].response == "đã kiểm tra")

        let renderer = PromptRenderer(catalog: .standard)
        let prompt = renderer.render(state.activeStage, in: state)
        #expect(prompt.contains("# Làm tiếp theo quyết định của người dùng"))
        #expect(prompt.contains("- Màu? → Đỏ"))
        #expect(prompt.hasSuffix(question))

        state.updateStage("b") { $0.enterResponse(""); $0.receiveResponse("xong") }
        #expect(!state.activeStage.isFollowingUpOnDecisions)
        #expect(!renderer.render(state.activeStage, in: state).contains("Làm tiếp"))
    }

    @Test func builtInWorkflowUsesEveryPreviousResult() {
        var state = WorkflowState.standard
        for stage in state.stages {
            state.select(stage.id)
            #expect(state.unusedPreviousStage == nil)
        }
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

@Suite struct DecisionTests {
    private let answer = """
    ## Nhận xét
    - [ ] không phải phương án
    ## Cần bạn chọn
    ### **Đồng bộ bằng gì?**
    Giải thích thêm.
    - [ ] Git (Khuyên dùng)
    - [x] **Server** riêng
    ### Chỉ có một phương án
    - [ ] A
    ## Khác
    ### Không thuộc mục chọn?
    - [ ] A
    - [ ] B
    """

    @Test func readsOnlyWellFormedQuestions() {
        let questions = DecisionQuestion.parse(answer)
        #expect(questions.map(\.title) == ["Đồng bộ bằng gì?"])
        #expect(questions.first?.options == [.init(text: "Git", isRecommended: true), .init(text: "Server riêng", isRecommended: false)])
        #expect(DecisionQuestion.parse("```\n\(answer)\n```").isEmpty)
        #expect(DecisionQuestion.parse("Bạn chọn A hay B?").isEmpty)
        #expect(DecisionQuestion.parse(DecisionQuestion.instruction).count == 1) // Mẫu trong prompt phải tự đọc được.
    }

    @Test func choiceTravelsWithTheAnswer() throws {
        var state = try WorkflowState(stages: [stage("a", response: answer), stage("b", prompt: "{{a}}"), stage("c", response: "không hỏi")])
        let renderer = PromptRenderer(catalog: .standard)
        let question = try #require(state.stages[0].questions.first)
        #expect(state.stages[0].unansweredQuestions == [question])
        #expect(renderer.render(state.stages[1], in: state).contains("Đồng bộ bằng gì? → Chưa quyết định"))

        state.updateStage("a") { $0.decide("Server riêng", for: question) }
        #expect(state.stages[0].unansweredQuestions.isEmpty)
        #expect(renderer.render(state.stages[1], in: state).hasSuffix("## Quyết định của người dùng\n- Đồng bộ bằng gì? → Server riêng"))
        #expect(state.stages[0].response == answer)
        #expect(state.stages[2].handoffText == "không hỏi")
        #expect(try JSONDecoder().decode(WorkflowState.self, from: JSONEncoder().encode(state)) == state)

        state.updateStage("a") { $0.decide("  ", for: question) }
        #expect(state.stages[0].unansweredQuestions == [question])
    }

    @Test func choiceIsIgnoredOnceQuestionIsGone() throws {
        var item = stage("a", response: answer)
        item.decide("Git", for: try #require(item.questions.first))
        item.enterResponse("viết lại")
        #expect(item.handoffText == "viết lại")
        item.enterResponse(answer)
        #expect(item.handoffText.contains("→ Git"))
    }

    @Test func feedbackCarriesChoices() throws {
        var state = try WorkflowState(stages: [stage("a", response: "r"), stage("b", response: answer)], activeStageID: "b")
        let question = try #require(state.activeStage.questions.first)
        state.updateStage("b") { $0.decide("ý riêng", for: question) }
        state.sendFeedback(to: "a")
        #expect(state.activeStage.progress.feedback?.text.contains("→ ý riêng") == true)
    }

    @Test func dataSavedBeforeDecisionsStillLoads() throws {
        let old = #"{"id":"a","title":"a","detail":"","agentID":"claude","promptTemplate":"","response":"r","isDone":true}"#
        #expect(try JSONDecoder().decode(HandoffStage.self, from: Data(old.utf8)).handoffText == "r")
    }
}

@Suite struct FeedbackTests {
    private let renderer = PromptRenderer(catalog: .standard)

    private func sent(buildPrompt: String = "Làm: {{a}}") throws -> WorkflowState {
        var state = try WorkflowState(stages: [
            stage("a", response: "yêu cầu", done: true), stage("b", prompt: buildPrompt, response: "bản một", done: true),
            stage("c", response: "lỗi {{a}}", done: true),
        ], activeStageID: "c")
        #expect(state.feedbackTargets.map(\.id) == ["b", "a"])
        state.sendFeedback(to: "b")
        return state
    }

    @Test func reopensStagesAndExtendsPrompt() throws {
        let state = try sent()
        #expect(state.activeStageID == "b")
        #expect(state.stages.map(\.isDone) == [true, false, false])
        let prompt = renderer.render(state.activeStage, in: state)
        #expect(prompt.hasPrefix("Làm: yêu cầu"))
        #expect(prompt.contains("chặng “c”\nlỗi {{a}}")) // Chữ trong góp ý không bị thay biến.
        #expect(prompt.contains("bản một"))
    }

    @Test func promptThatAlreadyUsesTheSourceIsNotExtended() throws {
        let state = try sent(buildPrompt: "Góp ý: {{c}}")
        #expect(renderer.render(state.activeStage, in: state) == "Góp ý: lỗi {{a}}")
    }

    @Test func usedOnceThenCleared() throws {
        var answered = try sent()
        answered.updateStage("b") { $0.receiveResponse("bản hai") }
        #expect(answered.activeStage.progress.feedback == nil)
        var completed = try sent()
        completed.toggleActiveStageDone()
        #expect(completed.stages[1].progress.feedback == nil)
        #expect(completed.activeStageID == "c") // Sửa xong thì kiểm tra lại.
    }

    @Test func ignoresLaterStagesAndEmptyAnswers() throws {
        var state = try WorkflowState(stages: [stage("a"), stage("b", response: "x")], activeStageID: "a")
        let before = state
        state.sendFeedback(to: "b")
        #expect(state == before)
        state = try WorkflowState(stages: [stage("a"), stage("b")], activeStageID: "b")
        state.sendFeedback(to: "a")
        #expect(state.activeStageID == "b")
    }

    @Test func survivesRelaunchAndOldDataStillLoads() throws {
        let state = try sent()
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(WorkflowState.self, from: data) == state)
        let old = #"{"id":"a","title":"a","detail":"","agentID":"claude","promptTemplate":"","response":"r","isDone":true}"#
        #expect(try JSONDecoder().decode(HandoffStage.self, from: Data(old.utf8)).progress.feedback == nil)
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

@Suite struct SharedWorkflowTests {
    private func shared(_ stages: HandoffStage..., run: String? = "r1") -> SharedWorkflow {
        SharedWorkflow(runID: run, stages: stages)
    }

    @Test func readsStateSavedBeforeSharing() throws {
        let old = #"{"stages":[{"id":"a","title":"a","detail":"","agentID":"claude","promptTemplate":"","response":"x","isDone":false}],"runID":"r1"}"#
        let state = try JSONDecoder().decode(WorkflowState.self, from: Data(old.utf8))
        #expect(state.sharing == nil)
        var sharing = state
        sharing.sharing = SharingState(base: state.shared)
        #expect(try JSONDecoder().decode(WorkflowState.self, from: JSONEncoder().encode(sharing)) == sharing)
    }

    @Test func sharedCopyDropsMachineOnlyFields() throws {
        var a = stage("a", response: "cũ")
        a.enterResponse("gõ tay")
        a.receiveResponse("tự về")
        a.awaitFile(since: .now)
        let copy = try #require(shared(a).stages.first)
        #expect(copy.progress.pendingResponse == nil)
        #expect(copy.progress.awaitingFileSince == nil)
        #expect(copy.response == "gõ tay")
        // Đọc lại từ JSON vẫn bằng nhau, nếu không mỗi lần kiểm tra sẽ tưởng có thay đổi.
        #expect(try JSONDecoder().decode(SharedWorkflow.self, from: JSONEncoder().encode(shared(a))) == shared(a))
    }

    @Test func editPermissionIsNeverShared() throws {
        var a = stage("a")
        a.allowsEditsWithoutAsking = true
        #expect(shared(a) == shared(stage("a")))
        // File do bản cũ hoặc người khác ghi có bật sẵn quyền thì cũng bị bỏ.
        let file = #"{"version":1,"runID":"r1","stages":[{"id":"a","title":"a","detail":"","agentID":"claude","promptTemplate":"","response":"","isDone":false,"allowsEditing":true}]}"#
        let decoded = try JSONDecoder().decode(SharedWorkflow.self, from: Data(file.utf8))
        #expect(decoded.stages.map(\.allowsEditsWithoutAsking) == [false])
    }

    @Test func adoptingKeepsLocalEditPermissionOnlyWithinTheSameRun() throws {
        var a = stage("a")
        a.allowsEditsWithoutAsking = true
        var remoteB = stage("b", response: "máy kia")
        remoteB.allowsEditsWithoutAsking = true
        var state = try WorkflowState(stages: [a, stage("b")], runID: "r1")
        try state.adopt(shared(stage("a", response: "máy kia"), remoteB))
        #expect(state.stages.map(\.allowsEditsWithoutAsking) == [true, false])
        try state.adopt(shared(stage("a"), run: "r2"))
        #expect(state.stages.map(\.allowsEditsWithoutAsking) == [false])
    }

    @Test func rejectsNewerFormat() {
        let newer = #"{"version":99,"stages":[]}"#
        #expect(throws: SharedWorkflow.FormatError.self) { try JSONDecoder().decode(SharedWorkflow.self, from: Data(newer.utf8)) }
    }

    @Test func mergesChangesToDifferentStages() {
        let base = shared(stage("a"), stage("b"))
        let merge = SharedMerge(
            local: shared(stage("a", response: "máy này"), stage("b")),
            base: base,
            remote: shared(stage("a"), stage("b", response: "máy kia"))
        )
        #expect(!merge.hasConflicts)
        #expect(merge.takingRemote == shared(stage("a", response: "máy này"), stage("b", response: "máy kia")))
        #expect(merge.keepingLocal == merge.takingRemote)
    }

    @Test func sameStageChangedOnBothSidesIsAConflict() {
        let merge = SharedMerge(
            local: shared(stage("a", response: "máy này"), stage("b")),
            base: shared(stage("a"), stage("b")),
            remote: shared(stage("a", response: "máy kia"), stage("b", done: true))
        )
        #expect(merge.conflicts == ["Chặng “a”"])
        #expect(merge.keepingLocal == shared(stage("a", response: "máy này"), stage("b", done: true)))
        #expect(merge.takingRemote == shared(stage("a", response: "máy kia"), stage("b", done: true)))
    }

    @Test func addsAndRemovesStagesFromEitherSide() {
        let merge = SharedMerge(
            local: shared(stage("a"), stage("b"), stage("mới")),
            base: shared(stage("a"), stage("b"), stage("c")),
            remote: shared(stage("a"), stage("c"))
        )
        #expect(!merge.hasConflicts)
        #expect(merge.takingRemote.stages.map(\.id) == ["a", "mới"])
    }

    @Test func removingAStageTheOtherSideEditedIsAConflict() {
        let merge = SharedMerge(
            local: shared(stage("a"), stage("b", response: "sửa")),
            base: shared(stage("a"), stage("b")),
            remote: shared(stage("a"))
        )
        #expect(merge.conflicts == ["Chặng “b”"])
        #expect(merge.keepingLocal.stages.map(\.id) == ["a", "b"])
        #expect(merge.takingRemote.stages.map(\.id) == ["a"])
    }

    @Test func newRunFromOneSideWinsOnlyIfTheOtherIsUnchanged() {
        let base = shared(stage("a", response: "cũ"))
        let fresh = shared(stage("a"), run: "r2")
        #expect(SharedMerge(local: base, base: base, remote: fresh).takingRemote == fresh)
        #expect(SharedMerge(local: fresh, base: base, remote: base).takingRemote == fresh)
        #expect(SharedMerge(local: shared(stage("a", response: "mới")), base: base, remote: fresh).hasConflicts)
    }

    @Test func firstSyncWithDifferentContentAsks() {
        #expect(SharedMerge(local: shared(stage("a")), base: nil, remote: shared(stage("b"))).hasConflicts)
        #expect(!SharedMerge(local: shared(stage("a")), base: nil, remote: shared(stage("a"))).hasConflicts)
    }

    @Test func adoptingKeepsSelectionAndMachineOnlyFields() throws {
        var a = stage("a")
        a.awaitFile(since: Date(timeIntervalSince1970: 5))
        var state = try WorkflowState(stages: [a, stage("b")], activeStageID: "b", runID: "r1")
        try state.adopt(shared(stage("a", response: "máy kia"), stage("b")))
        #expect(state.activeStageID == "b")
        #expect(state.stages[0].response == "máy kia")
        #expect(state.stages[0].progress.awaitingFileSince == Date(timeIntervalSince1970: 5))
        try state.adopt(shared(stage("a"), run: "r2"))
        #expect(state.runID == "r2")
        #expect(state.stages[0].progress.awaitingFileSince == nil)
    }
}
