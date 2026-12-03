import BackgroundTasks
import Flutter
import Network
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  static let backgroundRefreshTaskId = "org.snuffyslime.e305.background_refresh"
  private static let followedTagsIntervalDefaultsKey =
    "flutter.e305.settings.followed_tags_sync_interval_min.v1"

  private var networkStatusHandler: IOSNetworkStatusChannelHandler?
  private var storageHandler: IOSStorageChannelHandler?
  private var backgroundObserver: NSObjectProtocol?
  private var activeBackgroundRefreshEngine: FlutterEngine?
  private var activeBackgroundRefreshChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    IOSStorageChannelHandler.restoreSecurityScopedBookmarks()

    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: Self.backgroundRefreshTaskId,
      using: nil
    ) { [weak self] task in
      guard let refreshTask = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self?.handleBackgroundRefresh(task: refreshTask)
    }

    backgroundObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { _ in
      Self.scheduleBackgroundRefresh()
    }

    Self.scheduleBackgroundRefresh()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if IOSShareInRouter.shared.handleIncomingURL(url) {
      return true
    }
    return super.application(app, open: url, options: options)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    AiTaggerChannelHandler.register(with: messenger)
    SecureStorageChannelHandler.register(with: messenger)
    IOSNotificationsChannelHandler.register(with: messenger)
    IOSShareInRouter.shared.register(with: messenger)
    registerShareChannel(with: messenger)

    let storage = IOSStorageChannelHandler(messenger: messenger)
    self.storageHandler = storage

    let netHandler = IOSNetworkStatusChannelHandler(messenger: messenger)
    netHandler.start()
    self.networkStatusHandler = netHandler
  }

  static func scheduleBackgroundRefresh() {
    var intervalMinutes = 60
    if let stored = UserDefaults.standard.object(
      forKey: followedTagsIntervalDefaultsKey
    ) as? NSNumber {
      let value = stored.intValue
      if value > 0 {
        intervalMinutes = max(15, value)
      }
    }
    let request = BGAppRefreshTaskRequest(identifier: backgroundRefreshTaskId)
    request.earliestBeginDate = Date(timeIntervalSinceNow: TimeInterval(intervalMinutes * 60))
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      // Scheduling can fail on Simulator or when Background App Refresh is disabled.
    }
  }

  private func handleBackgroundRefresh(task: BGAppRefreshTask) {
    Self.scheduleBackgroundRefresh()

    let stateLock = NSLock()
    var completed = false

    let finish: (Bool) -> Void = { [weak self] success in
      stateLock.lock()
      if completed {
        stateLock.unlock()
        return
      }
      completed = true
      stateLock.unlock()

      DispatchQueue.main.async {
        self?.activeBackgroundRefreshChannel?.setMethodCallHandler(nil)
        self?.activeBackgroundRefreshChannel = nil
        self?.activeBackgroundRefreshEngine?.destroyContext()
        self?.activeBackgroundRefreshEngine = nil
        task.setTaskCompleted(success: success)
      }
    }

    task.expirationHandler = {
      finish(false)
    }

    Self.probeNetworkTypeOnce { [weak self] networkType in
      DispatchQueue.main.async {
        stateLock.lock()
        let alreadyCompleted = completed
        stateLock.unlock()
        if alreadyCompleted {
          return
        }
        guard let self = self else {
          finish(false)
          return
        }

        let engine = FlutterEngine(
          name: "e305_background_refresh",
          project: nil,
          allowHeadlessExecution: true
        )
        self.activeBackgroundRefreshEngine = engine

        let started = engine.run(
          withEntrypoint: "appleBackgroundRefreshEntrypoint",
          libraryURI: "package:e305/data/system/apple_background_refresh.dart",
          initialRoute: nil,
          entrypointArgs: [networkType]
        )
        if !started {
          finish(false)
          return
        }

        GeneratedPluginRegistrant.register(with: engine)
        let messenger = engine.binaryMessenger
        SecureStorageChannelHandler.register(with: messenger)
        IOSNotificationsChannelHandler.register(with: messenger)

        let refreshChannel = FlutterMethodChannel(
          name: "org.snuffyslime.e305/background_refresh",
          binaryMessenger: messenger
        )
        self.activeBackgroundRefreshChannel = refreshChannel
        refreshChannel.setMethodCallHandler { call, result in
          if call.method == "complete" {
            let args = call.arguments as? [String: Any]
            let success = (args?["success"] as? Bool) ?? false
            result(nil)
            finish(success)
          } else {
            result(FlutterMethodNotImplemented)
          }
        }
      }
    }
  }

  private static func probeNetworkTypeOnce(completion: @escaping (String) -> Void) {
    let monitor = NWPathMonitor()
    let queue = DispatchQueue(label: "org.snuffyslime.e305.bg_network_probe")
    let lock = NSLock()
    var resolved = false

    let resolveOnce: (String) -> Void = { networkType in
      lock.lock()
      if resolved {
        lock.unlock()
        return
      }
      resolved = true
      lock.unlock()
      monitor.cancel()
      completion(networkType)
    }

    monitor.pathUpdateHandler = { path in
      resolveOnce(IOSNetworkStatusChannelHandler.networkType(for: path))
    }
    monitor.start(queue: queue)

    queue.asyncAfter(deadline: .now() + 2.0) {
      resolveOnce("wifi")
    }
  }

  private func registerShareChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "shareText":
        guard let text = args?["text"] as? String, !text.isEmpty else {
          result(false)
          return
        }
        let subject = (args?["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.main.async {
          result(Self.presentActivitySheet(items: [text], subject: subject))
        }

      case "shareFile":
        let filePath = (args?["filePath"] as? String) ?? (args?["path"] as? String)
        guard let filePath = filePath,
              let safeURL = Self.isSafeShareFileURL(filePath) else {
          result(false)
          return
        }
        let subject = (args?["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (args?["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [Any] = [safeURL]
        if let text = text, !text.isEmpty {
          items.append(text)
        }
        DispatchQueue.main.async {
          result(Self.presentActivitySheet(items: items, subject: subject))
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static let blockedShareExtensions: [String] = [
    ".sqlite", ".sqlite-wal", ".sqlite-shm", ".sqlite-journal",
    ".db", ".db-wal", ".db-shm", ".db-journal",
    ".xml", ".plist", ".keychain", ".keychain-db",
    ".pem", ".key", ".p12", ".pfx",
  ]

  private static let blockedShareDirSegments: Set<String> = [
    "shared_prefs", "databases", "preferences", "keychains",
    ".ssh", ".gnupg", ".aws", ".kube",
  ]

  static func isSafeShareFileURL(_ rawPath: String) -> URL? {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains("\0") else { return nil }
    let fileManager = FileManager.default
    guard let attrs = try? fileManager.attributesOfItem(atPath: trimmed),
          let fileType = attrs[.type] as? FileAttributeType,
          fileType == .typeRegular else {
      return nil
    }
    let resolvedURL = URL(fileURLWithPath: trimmed).resolvingSymlinksInPath()
    guard let resolvedAttrs = try? fileManager.attributesOfItem(atPath: resolvedURL.path),
          let resolvedType = resolvedAttrs[.type] as? FileAttributeType,
          resolvedType == .typeRegular else {
      return nil
    }
    let lowerName = resolvedURL.lastPathComponent.lowercased()
    if blockedShareExtensions.contains(where: { lowerName.hasSuffix($0) }) {
      return nil
    }
    for component in resolvedURL.deletingLastPathComponent().pathComponents {
      if blockedShareDirSegments.contains(component.lowercased()) {
        return nil
      }
    }
    return resolvedURL
  }

  static let staleTempCutoffSeconds: TimeInterval = 24 * 60 * 60
  private static let isoBmffImageBrands: Set<String> = [
    "avif", "avis", "heic", "heix", "hevc", "hevx", "mif1", "msf1",
  ]

  static func pruneStaleEntries(in directory: URL) {
    let fileManager = FileManager.default
    let cutoff = Date().addingTimeInterval(-staleTempCutoffSeconds)
    guard let entries = try? fileManager.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else {
      return
    }
    for entry in entries {
      let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate) ?? Date.distantPast
      if modified < cutoff {
        try? fileManager.removeItem(at: entry)
      }
    }
  }

  static func sanitizeFileNameSegment(_ raw: String, fallbackName: String) -> String {
    let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
    let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned == "." || cleaned == ".." ||
       cleaned.allSatisfy({ $0 == "." }) {
      return fallbackName
    }
    return cleaned
  }

  static func hasValidImageMagicBytes(at url: URL) -> Bool {
    guard let handle = try? FileHandle(forReadingFrom: url) else {
      return false
    }
    defer { try? handle.close() }
    let header = handle.readData(ofLength: 12)
    let bytes = [UInt8](header)
    let length = bytes.count
    if length < 2 { return false }

    // BMP: 42 4D
    if bytes[0] == 0x42 && bytes[1] == 0x4D { return true }
    // JPEG: FF D8 FF
    if length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
      return true
    }
    // GIF87a / GIF89a
    if length >= 6, let sig6 = String(bytes: bytes[0..<6], encoding: .ascii),
       sig6 == "GIF87a" || sig6 == "GIF89a" {
      return true
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if length >= 8 &&
       bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 &&
       bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A {
      return true
    }
    // WEBP: RIFF....WEBP or ISO-BMFF HEIC/HEIF/AVIF: ....ftyp<brand>
    if length >= 12 {
      if let riff = String(bytes: bytes[0..<4], encoding: .ascii),
         let webp = String(bytes: bytes[8..<12], encoding: .ascii),
         riff == "RIFF" && webp == "WEBP" {
        return true
      }
      if let ftyp = String(bytes: bytes[4..<8], encoding: .ascii),
         let brand = String(bytes: bytes[8..<12], encoding: .ascii)?.lowercased(),
         ftyp == "ftyp" && isoBmffImageBrands.contains(brand) {
        return true
      }
    }
    return false
  }

  private static func presentActivitySheet(items: [Any], subject: String?) -> Bool {
    guard let presenter = topViewController() else {
      return false
    }
    let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
    if let subject = subject, !subject.isEmpty {
      activityVC.setValue(subject, forKey: "subject")
    }
    if let popover = activityVC.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(
        x: presenter.view.bounds.midX,
        y: presenter.view.bounds.midY,
        width: 1,
        height: 1
      )
      popover.permittedArrowDirections = []
    }
    presenter.present(activityVC, animated: true, completion: nil)
    return true
  }

  static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    let keyWindow = activeScene?.windows.first { $0.isKeyWindow } ?? activeScene?.windows.first
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}

final class IOSNotificationsChannelHandler {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/notifications",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      let center = UNUserNotificationCenter.current()
      switch call.method {
      case "requestPermission":
        center.getNotificationSettings { settings in
          switch settings.authorizationStatus {
          case .authorized, .provisional, .ephemeral:
            DispatchQueue.main.async { result(true) }
          case .notDetermined:
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
              DispatchQueue.main.async { result(granted) }
            }
          default:
            DispatchQueue.main.async { result(false) }
          }
        }

      case "show":
        let args = call.arguments as? [String: Any]
        let rawTitle = (args?["title"] as? String) ?? ""
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
          result(false)
          return
        }
        let body = (args?["body"] as? String) ?? ""
        let rawId = (args?["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let identifier = rawId.isEmpty ? UUID().uuidString : rawId
        let kind = (args?["kind"] as? String) ?? ""

        let enqueue: () -> Void = {
          let content = UNMutableNotificationContent()
          content.title = title
          content.body = body
          content.sound = .default
          if !kind.isEmpty {
            content.userInfo = ["kind": kind]
          }
          let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
          )
          center.add(request) { error in
            DispatchQueue.main.async {
              result(error == nil)
            }
          }
        }

        center.getNotificationSettings { settings in
          switch settings.authorizationStatus {
          case .authorized, .provisional, .ephemeral:
            enqueue()
          case .notDetermined:
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
              if granted {
                enqueue()
              } else {
                DispatchQueue.main.async { result(false) }
              }
            }
          default:
            DispatchQueue.main.async { result(false) }
          }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

final class IOSShareInRouter {
  static let shared = IOSShareInRouter()

  private let lock = NSLock()
  private var channel: FlutterMethodChannel?
  private var isDartReady = false
  private var pendingSharedImagePath: String?
  private var pendingSharedUrl: String?

  private static let supportedImageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "webp",
  ]

  private init() {}

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/share_in",
      binaryMessenger: messenger
    )
    lock.lock()
    self.channel = channel
    self.isDartReady = false
    lock.unlock()

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "consumePendingSharedImage":
        self.lock.lock()
        self.isDartReady = true
        let pending = self.pendingSharedImagePath
        self.pendingSharedImagePath = nil
        self.lock.unlock()
        result(pending)

      case "consumePendingSharedUrl":
        self.lock.lock()
        self.isDartReady = true
        let pending = self.pendingSharedUrl
        self.pendingSharedUrl = nil
        self.lock.unlock()
        result(pending)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @discardableResult
  func handleIncomingURL(_ url: URL) -> Bool {
    if url.isFileURL {
      let ext = url.pathExtension.lowercased()
      guard Self.supportedImageExtensions.contains(ext) else {
        return false
      }
      guard let copiedPath = Self.copySharedFileToTemp(url) else {
        return false
      }
      deliverImage(path: copiedPath)
      return true
    }

    let scheme = url.scheme?.lowercased() ?? ""
    if scheme == "e305" {
      guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
        return false
      }
      components.scheme = "https"
      guard let converted = components.string, !converted.isEmpty else {
        return false
      }
      deliverUrl(converted)
      return true
    }

    if scheme == "http" || scheme == "https" {
      let absolute = url.absoluteString
      guard !absolute.isEmpty else { return false }
      deliverUrl(absolute)
      return true
    }

    return false
  }

  private func deliverImage(path: String) {
    lock.lock()
    let activeChannel = isDartReady ? channel : nil
    if activeChannel == nil {
      pendingSharedImagePath = path
    }
    lock.unlock()

    if let activeChannel = activeChannel {
      DispatchQueue.main.async {
        activeChannel.invokeMethod("onSharedImage", arguments: path)
      }
    }
  }

  private func deliverUrl(_ urlString: String) {
    lock.lock()
    let activeChannel = isDartReady ? channel : nil
    if activeChannel == nil {
      pendingSharedUrl = urlString
    }
    lock.unlock()

    if let activeChannel = activeChannel {
      DispatchQueue.main.async {
        activeChannel.invokeMethod("onSharedUrl", arguments: urlString)
      }
    }
  }

  private static let maxSharedImageBytes: Int64 = 50 * 1024 * 1024

  private static func copySharedFileToTemp(_ url: URL) -> String? {
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let fileManager = FileManager.default
    guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
          let fileType = attrs[.type] as? FileAttributeType,
          fileType == .typeRegular,
          let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
          fileSize > 0 && fileSize <= maxSharedImageBytes else {
      return nil
    }
    guard AppDelegate.hasValidImageMagicBytes(at: url) else {
      return nil
    }

    let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("shared_in", isDirectory: true)
    do {
      try fileManager.createDirectory(at: tempRoot, withIntermediateDirectories: true)
      AppDelegate.pruneStaleEntries(in: tempRoot)
      let ext = url.pathExtension.lowercased()
      let fallback = ext.isEmpty ? "shared_image" : "shared.\(ext)"
      let safeName = AppDelegate.sanitizeFileNameSegment(
        url.lastPathComponent,
        fallbackName: fallback
      )
      let destination = tempRoot.appendingPathComponent("\(UUID().uuidString)_\(safeName)")
      if fileManager.fileExists(atPath: destination.path) {
        try fileManager.removeItem(at: destination)
      }
      try fileManager.copyItem(at: url, to: destination)
      let copiedSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
      if copiedSize <= 0 || copiedSize > maxSharedImageBytes ||
         !AppDelegate.hasValidImageMagicBytes(at: destination) {
        try? fileManager.removeItem(at: destination)
        return nil
      }
      return destination.path
    } catch {
      return nil
    }
  }
}

private final class IOSStorageChannelHandler {
  private static let bookmarksDefaultsKey = "e305.storage.securityScopedBookmarks"
  private static let bookmarkLock = NSLock()
  private static var activeSecurityScopedURLs: [String: URL] = [:]

  private let channel: FlutterMethodChannel
  private var activeSessions: [UUID: AnyObject] = [:]

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/storage",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "pickDirectory":
        DispatchQueue.main.async {
          self.presentDirectoryPicker(result: result)
        }

      case "pickMediaFile", "pickMediaFiles":
        let allowMultiple = (call.method == "pickMediaFiles")
        DispatchQueue.main.async {
          self.presentMediaPicker(allowMultiple: allowMultiple, result: result)
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func restoreSecurityScopedBookmarks() {
    bookmarkLock.lock()
    defer { bookmarkLock.unlock() }

    guard let saved = UserDefaults.standard.dictionary(
      forKey: bookmarksDefaultsKey
    ) as? [String: Data], !saved.isEmpty else {
      return
    }

    var updated = saved
    var changed = false

    for (storedPath, bookmarkData) in saved {
      var isStale = false
      guard let resolvedURL = try? URL(
        resolvingBookmarkData: bookmarkData,
        options: [],
        relativeTo: nil,
        bookmarkDataIsStale: &isStale
      ) else {
        continue
      }

      if activeSecurityScopedURLs[resolvedURL.path] == nil {
        if resolvedURL.startAccessingSecurityScopedResource() {
          activeSecurityScopedURLs[resolvedURL.path] = resolvedURL
        }
      }

      if isStale || resolvedURL.path != storedPath {
        if let refreshed = try? resolvedURL.bookmarkData(
          options: .minimalBookmark,
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        ) {
          if resolvedURL.path != storedPath {
            updated.removeValue(forKey: storedPath)
          }
          updated[resolvedURL.path] = refreshed
          changed = true
        }
      }
    }

    if changed {
      UserDefaults.standard.set(updated, forKey: bookmarksDefaultsKey)
    }
  }

  static func persistAndActivateDirectoryBookmark(for url: URL) {
    bookmarkLock.lock()
    defer { bookmarkLock.unlock() }

    if activeSecurityScopedURLs[url.path] == nil {
      if url.startAccessingSecurityScopedResource() {
        activeSecurityScopedURLs[url.path] = url
      }
    }

    guard let bookmarkData = try? url.bookmarkData(
      options: .minimalBookmark,
      includingResourceValuesForKeys: nil,
      relativeTo: nil
    ) else {
      return
    }

    var saved = (UserDefaults.standard.dictionary(
      forKey: bookmarksDefaultsKey
    ) as? [String: Data]) ?? [:]
    saved[url.path] = bookmarkData
    UserDefaults.standard.set(saved, forKey: bookmarksDefaultsKey)
  }

  private func presentDirectoryPicker(result: @escaping FlutterResult) {
    guard let presenter = AppDelegate.topViewController() else {
      result(nil)
      return
    }
    let sessionId = UUID()
    let session = DirectoryPickerSession(result: result) { [weak self] in
      self?.activeSessions.removeValue(forKey: sessionId)
    }
    activeSessions[sessionId] = session

    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.allowsMultipleSelection = false
    picker.delegate = session
    picker.presentationController?.delegate = session
    presenter.present(picker, animated: true, completion: nil)
  }

  private func presentMediaPicker(allowMultiple: Bool, result: @escaping FlutterResult) {
    guard let presenter = AppDelegate.topViewController() else {
      result(allowMultiple ? [] : nil)
      return
    }
    let sessionId = UUID()
    let session = MediaPickerSession(
      allowMultiple: allowMultiple,
      presenter: presenter,
      result: result
    ) { [weak self] in
      self?.activeSessions.removeValue(forKey: sessionId)
    }
    activeSessions[sessionId] = session
    session.presentActionSheet()
  }

  static func mediaContentTypes() -> [UTType] {
    var types: [UTType] = [.png, .jpeg, .gif, .webP, .mpeg4Movie]
    if let webm = UTType(filenameExtension: "webm") {
      types.append(webm)
    }
    return types
  }

  private static let maxPickedMediaBytes: Int64 = 150 * 1024 * 1024

  private static func isVideoMedia(extension ext: String, fallbackType: UTType?) -> Bool {
    let lower = ext.lowercased()
    if lower == "mp4" || lower == "webm" || lower == "mov" || lower == "m4v" {
      return true
    }
    if let type = fallbackType, type.conforms(to: .movie) || type.conforms(to: .video) {
      return true
    }
    return false
  }

  static func copyPickedMediaToTemp(
    from sourceURL: URL,
    fallbackType: UTType?,
    useSecurityScope: Bool
  ) -> [String: Any]? {
    let accessed = useSecurityScope ? sourceURL.startAccessingSecurityScopedResource() : false
    defer {
      if accessed {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let fileManager = FileManager.default
    guard let attrs = try? fileManager.attributesOfItem(atPath: sourceURL.path),
          let fileType = attrs[.type] as? FileAttributeType,
          fileType == .typeRegular,
          let sourceSize = (attrs[.size] as? NSNumber)?.int64Value,
          sourceSize > 0 && sourceSize <= maxPickedMediaBytes else {
      return nil
    }

    let pickedRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("picked_media", isDirectory: true)
    let folder = pickedRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)

    let ext = sourceURL.pathExtension.isEmpty
      ? (fallbackType?.preferredFilenameExtension ?? "bin")
      : sourceURL.pathExtension
    let fallbackName = "media.\(ext)"
    var fileName = AppDelegate.sanitizeFileNameSegment(
      sourceURL.lastPathComponent,
      fallbackName: fallbackName
    )
    if URL(fileURLWithPath: fileName).pathExtension.isEmpty,
       let preferredExt = fallbackType?.preferredFilenameExtension,
       !preferredExt.isEmpty {
      fileName = "\(fileName).\(preferredExt)"
    }

    let isVideo = isVideoMedia(extension: URL(fileURLWithPath: fileName).pathExtension, fallbackType: fallbackType)
    if !isVideo && !AppDelegate.hasValidImageMagicBytes(at: sourceURL) {
      return nil
    }

    let destination = folder.appendingPathComponent(fileName)
    do {
      try fileManager.createDirectory(at: pickedRoot, withIntermediateDirectories: true)
      AppDelegate.pruneStaleEntries(in: pickedRoot)
      try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
      if fileManager.fileExists(atPath: destination.path) {
        try fileManager.removeItem(at: destination)
      }
      try fileManager.copyItem(at: sourceURL, to: destination)
      let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      if size <= 0 || Int64(size) > maxPickedMediaBytes ||
         (!isVideo && !AppDelegate.hasValidImageMagicBytes(at: destination)) {
        try? fileManager.removeItem(at: folder)
        return nil
      }
      return [
        "path": destination.path,
        "name": destination.lastPathComponent,
        "size": size,
        "mimeType": mimeType(forExtension: destination.pathExtension, fallbackType: fallbackType),
      ]
    } catch {
      try? fileManager.removeItem(at: folder)
      return nil
    }
  }

  static func mimeType(forExtension ext: String, fallbackType: UTType?) -> String {
    switch ext.lowercased() {
    case "png":
      return "image/png"
    case "jpg", "jpeg":
      return "image/jpeg"
    case "gif":
      return "image/gif"
    case "webp":
      return "image/webp"
    case "mp4":
      return "video/mp4"
    case "webm":
      return "video/webm"
    default:
      if let mime = fallbackType?.preferredMIMEType, !mime.isEmpty {
        return mime
      }
      return "application/octet-stream"
    }
  }
}

private final class DirectoryPickerSession: NSObject,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  private let result: FlutterResult
  private let onCleanup: () -> Void
  private var completed = false

  init(result: @escaping FlutterResult, onCleanup: @escaping () -> Void) {
    self.result = result
    self.onCleanup = onCleanup
    super.init()
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let url = urls.first else {
      finish(with: nil)
      return
    }
    IOSStorageChannelHandler.persistAndActivateDirectoryBookmark(for: url)
    let path = url.path
    let label = url.lastPathComponent.isEmpty ? path : url.lastPathComponent
    finish(with: [
      "uri": path,
      "label": label,
    ])
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(with: nil)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(with: nil)
  }

  private func finish(with value: Any?) {
    let deliver = {
      guard !self.completed else { return }
      self.completed = true
      self.result(value)
      self.onCleanup()
    }
    if Thread.isMainThread {
      deliver()
    } else {
      DispatchQueue.main.async(execute: deliver)
    }
  }
}

private final class MediaPickerSession: NSObject,
  PHPickerViewControllerDelegate,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  private let allowMultiple: Bool
  private weak var presenter: UIViewController?
  private let result: FlutterResult
  private let onCleanup: () -> Void
  private var completed = false
  private var transitionedToChildPicker = false

  init(
    allowMultiple: Bool,
    presenter: UIViewController,
    result: @escaping FlutterResult,
    onCleanup: @escaping () -> Void
  ) {
    self.allowMultiple = allowMultiple
    self.presenter = presenter
    self.result = result
    self.onCleanup = onCleanup
    super.init()
  }

  func presentActionSheet() {
    guard let presenter = presenter else {
      finishCancelled()
      return
    }
    let alert = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
    alert.addAction(UIAlertAction(title: "Photo Library", style: .default) { [weak self] _ in
      self?.transitionedToChildPicker = true
      self?.presentPhotoPicker()
    })
    alert.addAction(UIAlertAction(title: "Browse Files", style: .default) { [weak self] _ in
      self?.transitionedToChildPicker = true
      self?.presentDocumentPicker()
    })
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
      self?.finishCancelled()
    })
    if let popover = alert.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(
        x: presenter.view.bounds.midX,
        y: presenter.view.bounds.midY,
        width: 1,
        height: 1
      )
      popover.permittedArrowDirections = []
    }
    alert.presentationController?.delegate = self
    presenter.present(alert, animated: true, completion: nil)
  }

  private func presentPhotoPicker() {
    guard let presenter = presenter ?? AppDelegate.topViewController() else {
      finishCancelled()
      return
    }
    var config = PHPickerConfiguration()
    config.filter = .any(of: [.images, .videos])
    config.selectionLimit = allowMultiple ? 0 : 1
    let picker = PHPickerViewController(configuration: config)
    picker.delegate = self
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true, completion: nil)
  }

  private func presentDocumentPicker() {
    guard let presenter = presenter ?? AppDelegate.topViewController() else {
      finishCancelled()
      return
    }
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: IOSStorageChannelHandler.mediaContentTypes(),
      asCopy: true
    )
    picker.allowsMultipleSelection = allowMultiple
    picker.delegate = self
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true, completion: nil)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true, completion: nil)
    guard !results.isEmpty else {
      finishCancelled()
      return
    }

    let preferredTypes = IOSStorageChannelHandler.mediaContentTypes()
    let group = DispatchGroup()
    let lock = NSLock()
    var ordered = [[String: Any]?](repeating: nil, count: results.count)

    for (index, item) in results.enumerated() {
      let provider = item.itemProvider
      let targetType: UTType?
      if let matched = preferredTypes.first(where: {
        provider.hasItemConformingToTypeIdentifier($0.identifier)
      }) {
        targetType = matched
      } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
        targetType = .jpeg
      } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
        targetType = .mpeg4Movie
      } else {
        targetType = nil
      }

      guard let resolvedType = targetType else {
        continue
      }

      group.enter()
      provider.loadFileRepresentation(forTypeIdentifier: resolvedType.identifier) { tempURL, _ in
        defer { group.leave() }
        guard let tempURL = tempURL else { return }
        if let mapped = IOSStorageChannelHandler.copyPickedMediaToTemp(
          from: tempURL,
          fallbackType: resolvedType,
          useSecurityScope: false
        ) {
          lock.lock()
          ordered[index] = mapped
          lock.unlock()
        }
      }
    }

    group.notify(queue: .main) { [weak self] in
      guard let self = self else { return }
      let maps = ordered.compactMap { $0 }
      if self.allowMultiple {
        self.finish(with: maps)
      } else {
        self.finish(with: maps.first)
      }
    }
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard !urls.isEmpty else {
      finishCancelled()
      return
    }
    let allowMultiple = self.allowMultiple
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let maps = urls.compactMap {
        IOSStorageChannelHandler.copyPickedMediaToTemp(
          from: $0,
          fallbackType: nil,
          useSecurityScope: true
        )
      }
      guard let self = self else { return }
      if allowMultiple {
        self.finish(with: maps)
      } else {
        self.finish(with: maps.first)
      }
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finishCancelled()
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if presentationController.presentedViewController is UIAlertController,
       transitionedToChildPicker {
      return
    }
    finishCancelled()
  }

  private func finishCancelled() {
    finish(with: allowMultiple ? [] : nil)
  }

  private func finish(with value: Any?) {
    let deliver = {
      guard !self.completed else { return }
      self.completed = true
      self.result(value)
      self.onCleanup()
    }
    if Thread.isMainThread {
      deliver()
    } else {
      DispatchQueue.main.async(execute: deliver)
    }
  }
}

private final class IOSNetworkStatusChannelHandler {
  private let channel: FlutterMethodChannel
  private let monitor = NWPathMonitor()
  private let queue = DispatchQueue(label: "org.snuffyslime.e305.network_status")
  private let lock = NSLock()
  private var currentType: String = "wifi"

  init(messenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/network_status",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result("wifi")
        return
      }
      if call.method == "getNetworkType" || call.method == "getNetworkStatus" {
        result(self.readCurrentType())
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func start() {
    monitor.pathUpdateHandler = { [weak self] path in
      guard let self = self else { return }
      let next = Self.networkType(for: path)
      let changed = self.updateCurrentType(next)
      if changed {
        DispatchQueue.main.async {
          self.channel.invokeMethod("networkChanged", arguments: next)
        }
      }
    }
    monitor.start(queue: queue)
  }

  deinit {
    monitor.cancel()
  }

  private func readCurrentType() -> String {
    lock.lock()
    defer { lock.unlock() }
    return currentType
  }

  private func updateCurrentType(_ next: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if currentType == next {
      return false
    }
    currentType = next
    return true
  }

  static func networkType(for path: NWPath) -> String {
    guard path.status == .satisfied else {
      return "none"
    }
    if path.usesInterfaceType(.cellular) || path.isExpensive {
      return "cellular"
    }
    if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
      return "wifi"
    }
    return "wifi"
  }
}
