import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate, UNUserNotificationCenterDelegate {
  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    MainFlutterWindow.restoreSecurityScopedBookmarks()
    if Bundle.main.bundleIdentifier != nil {
      UNUserNotificationCenter.current().delegate = self
    }
  }

  override func applicationWillTerminate(_ notification: Notification) {
    MainFlutterWindow.stopAllSecurityScopedBookmarks()
    super.applicationWillTerminate(notification)
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    if !MacShareInRouter.shared.handleIncomingURLs(urls) {
      super.application(application, open: urls)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }
}
