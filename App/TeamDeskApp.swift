import SwiftUI
import TeamDeskPlatform
import TeamDeskUI

@main
struct TeamDeskApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Team Desk", id: "main") {
            RootView(model: delegate.model)
                .frame(minWidth: 900, minHeight: 650)
        }
        .defaultSize(width: 1080, height: 760)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Nơi duy nhất chọn implementation cho từng interface.
    let model = WorkflowModel(
        store: UserDefaultsWorkflowStore(),
        templateStore: UserDefaultsTemplateStore(),
        launcher: MacAgentLauncher(),
        clipboard: SystemClipboard(),
        files: MacFileOpener(),
        tracker: SnapshotChangeTracker(),
        inbox: FileResultInbox(),
        runner: CommandLineAgentRunner(),
        sync: FileSharedWorkflow()
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await model.pruneOldSnapshotsOnLaunch() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let run = model.activeRun else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "\(run.agentName) đang chạy"
        alert.informativeText = "Thoát bây giờ sẽ dừng agent và mất kết quả của lượt này."
        alert.addButton(withTitle: "Tiếp tục chạy")
        alert.addButton(withTitle: "Dừng và thoát")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.cancelRun()
        model.saveNow()
    }
}
