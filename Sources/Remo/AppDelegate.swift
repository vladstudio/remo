import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var appModel: AppModel?

    func configure(model: AppModel) {
        self.appModel = model
    }

    func applicationWillTerminate(_ notification: Notification) {
        appModel?.transferManager?.cancelAll()
    }
}
