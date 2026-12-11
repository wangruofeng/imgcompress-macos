import SwiftUI
import AppKit

@main struct ImgCompressApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared
    @Environment(\.openWindow) private var openWindow
    var body: some Scene {
        Window("ImgCompress", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 860, minHeight: 580)
                .onOpenURL { model.add([$0]) }
        }
        .defaultSize(width: 1020, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("显示主窗口") { openWindow(id: "main") }.keyboardShortcut("n")
                Button("添加图片…") { model.chooseImages() }.keyboardShortcut("o")
                    .disabled(!model.canRemove)
            }
            CommandGroup(replacing: .pasteboard) {
                Button("粘贴图片") { model.paste() }.keyboardShortcut("v")
                    .disabled(!model.canRemove)
            }
        }
        Window("图片对比", id: "comparison") {
            if let pair = model.comparisonPair { ComparisonView(pair: pair).id(pair) }
        }
        .defaultSize(width: 1080, height: 760)
        .windowResizability(.contentMinSize)
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        if model.isExporting { return .terminateCancel }
        guard model.isRunning else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "图片仍在处理中"
        alert.informativeText = "退出会清除尚未导出的临时结果。"
        alert.addButton(withTitle: "继续处理"); alert.addButton(withTitle: "停止并退出")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        model.cancel()
        Task { await model.waitForCompletion(); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.cleanup() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { sender.windows.first?.makeKeyAndOrderFront(nil) }
        return true
    }
}
