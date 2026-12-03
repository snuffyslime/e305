import Cocoa
import FlutterMacOS
import Network
import UniformTypeIdentifiers
import UserNotifications

class MainFlutterWindow: NSWindow {
  private static let bookmarksDefaultsKey = "e305.storage.securityScopedBookmarks"
  private static let bookmarkLock = NSLock()
  private static var activeSecurityScopedURLs: [String: URL] = [:]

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

  private var networkStatusHandler: MacNetworkStatusChannelHandler?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    Self.restoreSecurityScopedBookmarks()

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    AiTaggerChannelHandler.register(with: messenger)
    SecureStorageChannelHandler.register(with: messenger)
    MacNotificationsChannelHandler.register(with: messenger)
    MacShareInRouter.shared.register(with: messenger)
    registerStorageChannel(with: messenger)
    registerShareChannel(with: messenger)

    let netHandler = MacNetworkStatusChannelHandler(messenger: messenger)
    netHandler.start()
    self.networkStatusHandler = netHandler

    super.awakeFromNib()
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
        options: [.withSecurityScope],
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
          options: [.withSecurityScope],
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
      options: [.withSecurityScope],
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

  static func stopAllSecurityScopedBookmarks() {
    bookmarkLock.lock()
    let urls = Array(activeSecurityScopedURLs.values)
    activeSecurityScopedURLs.removeAll()
    bookmarkLock.unlock()

    for url in urls {
      url.stopAccessingSecurityScopedResource()
    }
  }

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

  private func registerStorageChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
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
          let panel = NSOpenPanel()
          panel.title = "Select Folder"
          panel.prompt = "Select"
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          panel.allowsMultipleSelection = false
          panel.canCreateDirectories = true
          panel.beginSheetModal(for: self) { response in
            guard response == .OK, let url = panel.url else {
              result(nil)
              return
            }
            Self.persistAndActivateDirectoryBookmark(for: url)
            let path = url.path
            let label = url.lastPathComponent.isEmpty ? path : url.lastPathComponent
            result([
              "uri": path,
              "label": label,
            ])
          }
        }

      case "pickMediaFile", "pickMediaFiles":
        let allowMultiple = (call.method == "pickMediaFiles")
        DispatchQueue.main.async {
          let panel = NSOpenPanel()
          panel.title = allowMultiple ? "Select Media Files" : "Select Media File"
          panel.prompt = "Open"
          panel.canChooseFiles = true
          panel.canChooseDirectories = false
          panel.allowsMultipleSelection = allowMultiple
          let extensions = ["png", "jpg", "jpeg", "gif", "webp", "mp4", "webm"]
          let contentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
          if !contentTypes.isEmpty {
            panel.allowedContentTypes = contentTypes
          }
          panel.beginSheetModal(for: self) { response in
            guard response == .OK else {
              result(allowMultiple ? [] : nil)
              return
            }
            if allowMultiple {
              let mapped = panel.urls.map { Self.pickedMediaMap(for: $0) }
              result(mapped)
            } else if let url = panel.url {
              result(Self.pickedMediaMap(for: url))
            } else {
              result(nil)
            }
          }
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerShareChannel(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/share",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "shareText":
        guard let text = args?["text"] as? String, !text.isEmpty else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          if let view = self?.contentView,
             !NSSharingService.sharingServices(forItems: [text]).isEmpty {
            let picker = NSSharingServicePicker(items: [text])
            let anchor = NSRect(
              x: view.bounds.midX,
              y: view.bounds.midY,
              width: 1,
              height: 1
            )
            picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
            result(true)
            return
          }
          let pasteboard = NSPasteboard.general
          pasteboard.clearContents()
          let copied = pasteboard.setString(text, forType: .string)
          result(copied ? "copied" : false)
        }

      case "shareFile":
        let filePath = (args?["filePath"] as? String) ?? (args?["path"] as? String)
        guard let filePath = filePath,
              let fileURL = Self.isSafeShareFileURL(filePath) else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          if let view = self?.contentView,
             !NSSharingService.sharingServices(forItems: [fileURL]).isEmpty {
            let picker = NSSharingServicePicker(items: [fileURL])
            let anchor = NSRect(
              x: view.bounds.midX,
              y: view.bounds.midY,
              width: 1,
              height: 1
            )
            picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
            result(true)
            return
          }
          let pasteboard = NSPasteboard.general
          pasteboard.clearContents()
          let copied = pasteboard.writeObjects([fileURL as NSURL])
          result(copied ? "copied" : false)
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func pickedMediaMap(for url: URL) -> [String: Any] {
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    return [
      "path": url.path,
      "name": url.lastPathComponent,
      "size": size,
      "mimeType": mimeType(forExtension: url.pathExtension),
    ]
  }

  private static func mimeType(forExtension ext: String) -> String {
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
      return "application/octet-stream"
    }
  }
}

final class MacNotificationsChannelHandler {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.snuffyslime.e305/notifications",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard Bundle.main.bundleIdentifier != nil else {
        result(false)
        return
      }
      let center = UNUserNotificationCenter.current()
      switch call.method {
      case "requestPermission":
        center.getNotificationSettings { settings in
          switch settings.authorizationStatus {
          case .authorized, .provisional:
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
          case .authorized, .provisional:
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

final class MacShareInRouter {
  static let shared = MacShareInRouter()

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
  func handleIncomingURLs(_ urls: [URL]) -> Bool {
    for url in urls {
      if handleIncomingURL(url) {
        return true
      }
    }
    return false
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
  private static let staleTempCutoffSeconds: TimeInterval = 24 * 60 * 60
  private static let isoBmffImageBrands: Set<String> = [
    "avif", "avis", "heic", "heix", "hevc", "hevx", "mif1", "msf1",
  ]

  private static func pruneStaleEntries(in directory: URL) {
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

  private static func sanitizeFileNameSegment(_ raw: String, fallbackExt: String) -> String {
    let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|").union(.controlCharacters)
    let cleaned = raw.components(separatedBy: invalid).joined(separator: "_")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if cleaned.isEmpty || cleaned == "." || cleaned == ".." ||
       cleaned.allSatisfy({ $0 == "." }) {
      return fallbackExt.isEmpty ? "shared_image" : "shared.\(fallbackExt)"
    }
    return cleaned
  }

  private static func hasValidImageMagicBytes(at url: URL) -> Bool {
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
    guard hasValidImageMagicBytes(at: url) else {
      return nil
    }

    let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("shared_in", isDirectory: true)
    do {
      try fileManager.createDirectory(at: tempRoot, withIntermediateDirectories: true)
      pruneStaleEntries(in: tempRoot)
      let safeName = sanitizeFileNameSegment(
        url.lastPathComponent,
        fallbackExt: url.pathExtension.lowercased()
      )
      let destination = tempRoot.appendingPathComponent("\(UUID().uuidString)_\(safeName)")
      if fileManager.fileExists(atPath: destination.path) {
        try fileManager.removeItem(at: destination)
      }
      try fileManager.copyItem(at: url, to: destination)
      let copiedSize = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
      if copiedSize <= 0 || copiedSize > maxSharedImageBytes ||
         !hasValidImageMagicBytes(at: destination) {
        try? fileManager.removeItem(at: destination)
        return nil
      }
      return destination.path
    } catch {
      return nil
    }
  }
}

private final class MacNetworkStatusChannelHandler {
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

  private static func networkType(for path: NWPath) -> String {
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
