import Cocoa
import FlutterMacOS
import Foundation
import Security

/// Native macOS Keychain bridge for `org.snuffyslime.e305/secure_storage`.
///
/// Uses the standard user Keychain (`kSecClassGenericPassword` without
/// `kSecUseDataProtectionKeychain`) so unsigned/ad-hoc local sandboxed builds
/// avoid `errSecMissingEntitlement` (`-34018`).
final class SecureStorageChannelHandler {
  static let channelName = "org.snuffyslime.e305/secure_storage"
  private static let maxKeyLength = 256
  private static let queue = DispatchQueue(label: "org.snuffyslime.e305.secure_storage")

  private static var serviceName: String {
    Bundle.main.bundleIdentifier ?? "org.snuffyslime.e305"
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "read":
        guard let key = validatedKey(from: args) else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing or invalid key.", details: nil))
          return
        }
        queue.async {
          let outcome = readSecret(key: key)
          DispatchQueue.main.async {
            switch outcome {
            case .success(let value):
              result(value)
            case .failure(let error):
              result(error)
            }
          }
        }

      case "write":
        guard let key = validatedKey(from: args), let value = args?["value"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing or invalid key or value.", details: nil))
          return
        }
        queue.async {
          let error = writeSecret(key: key, value: value)
          DispatchQueue.main.async {
            if let error = error {
              result(error)
            } else {
              result(nil)
            }
          }
        }

      case "delete":
        guard let key = validatedKey(from: args) else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing or invalid key.", details: nil))
          return
        }
        queue.async {
          let error = deleteSecret(key: key)
          DispatchQueue.main.async {
            if let error = error {
              result(error)
            } else {
              result(nil)
            }
          }
        }

      case "deleteAll":
        queue.async {
          let error = deleteAllSecrets()
          DispatchQueue.main.async {
            if let error = error {
              result(error)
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

  private static func validatedKey(from args: [String: Any]?) -> String? {
    guard let key = args?["key"] as? String else { return nil }
    let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || key.count > maxKeyLength {
      return nil
    }
    return key
  }

  private enum ReadOutcome {
    case success(String?)
    case failure(FlutterError)
  }

  private static func readSecret(key: String) -> ReadOutcome {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
      kSecAttrSynchronizable as String: kCFBooleanFalse!,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound {
      return .success(nil)
    }
    guard status == errSecSuccess else {
      return .failure(
        FlutterError(
          code: "SECURE_STORAGE_ERROR",
          message: "Keychain read failed (status \(status)).",
          details: nil
        )
      )
    }
    guard let data = item as? Data, let decoded = String(data: data, encoding: .utf8) else {
      return .success(nil)
    }
    return .success(decoded)
  }

  private static func writeSecret(key: String, value: String) -> FlutterError? {
    guard let data = value.data(using: .utf8) else {
      return FlutterError(code: "INVALID_ARGS", message: "Invalid UTF-8 value.", details: nil)
    }
    let baseQuery: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
      kSecAttrSynchronizable as String: kCFBooleanFalse!,
    ]
    let updateAttributes: [String: Any] = [
      kSecValueData as String: data,
      kSecAttrLabel as String: "e305 Secure Storage",
    ]
    var addQuery = baseQuery
    addQuery[kSecValueData as String] = data
    addQuery[kSecAttrLabel as String] = "e305 Secure Storage"

    var status = SecItemAdd(addQuery as CFDictionary, nil)
    if status == errSecDuplicateItem {
      status = SecItemUpdate(baseQuery as CFDictionary, updateAttributes as CFDictionary)
    }
    guard status == errSecSuccess else {
      return FlutterError(
        code: "SECURE_STORAGE_ERROR",
        message: "Keychain write failed (status \(status)).",
        details: nil
      )
    }
    return nil
  }

  private static func deleteSecret(key: String) -> FlutterError? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrAccount as String: key,
      kSecAttrSynchronizable as String: kCFBooleanFalse!,
    ]
    let status = SecItemDelete(query as CFDictionary)
    if status == errSecSuccess || status == errSecItemNotFound {
      return nil
    }
    return FlutterError(
      code: "SECURE_STORAGE_ERROR",
      message: "Keychain delete failed (status \(status)).",
      details: nil
    )
  }

  private static func deleteAllSecrets() -> FlutterError? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: serviceName,
      kSecAttrSynchronizable as String: kCFBooleanFalse!,
    ]
    let status = SecItemDelete(query as CFDictionary)
    if status == errSecSuccess || status == errSecItemNotFound {
      return nil
    }
    return FlutterError(
      code: "SECURE_STORAGE_ERROR",
      message: "Keychain deleteAll failed (status \(status)).",
      details: nil
    )
  }
}
