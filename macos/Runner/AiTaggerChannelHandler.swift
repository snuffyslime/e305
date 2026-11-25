import Cocoa
import FlutterMacOS

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Native macOS bridge for Apple Intelligence multimodal image tagging
/// (requires macOS 27+ with FoundationModels Attachment API).
final class AiTaggerChannelHandler {
  static let channelName = "org.snuffyslime.e305/ai_tagger"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isOnnxSupported":
        result(false)
      case "checkGeminiNanoStatus":
        result("unavailable")
      case "checkAppleIntelligenceStatus":
        result(checkAvailability())
      case "analyzeWithAppleIntelligence":
        guard
          let args = call.arguments as? [String: Any],
          let imagePath = args["imagePath"] as? String,
          let prompt = args["prompt"] as? String
        else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing imagePath or prompt.", details: nil))
          return
        }
        analyzeImage(imagePath: imagePath, prompt: prompt, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func checkAvailability() -> String {
    #if canImport(FoundationModels)
    #if E305_APPLE_MULTIMODAL_FOUNDATION_MODELS
    if #available(macOS 27.0, *) {
      switch SystemLanguageModel.default.availability {
      case .available:
        return "available"
      case .unavailable:
        return "unavailable"
      @unknown default:
        return "unavailable"
      }
    }
    #endif
    if #available(macOS 26.0, *) {
      return "requires_os_27"
    }
    #endif
    return "unavailable"
  }

  private static func isRegularNonSymlinkFile(path: String) -> URL? {
    let rawUrl = URL(fileURLWithPath: path)
    let resolvedUrl = rawUrl.resolvingSymlinksInPath()
    guard
      let values = try? rawUrl.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
      values.isSymbolicLink != true,
      let resolvedValues = try? resolvedUrl.resourceValues(forKeys: [.isRegularFileKey]),
      resolvedValues.isRegularFile == true
    else {
      return nil
    }
    return resolvedUrl
  }

  private static func analyzeImage(
    imagePath: String,
    prompt: String,
    result: @escaping FlutterResult
  ) {
    #if canImport(FoundationModels) && E305_APPLE_MULTIMODAL_FOUNDATION_MODELS
    if #available(macOS 27.0, *) {
      guard let fileUrl = isRegularNonSymlinkFile(path: imagePath) else {
        result(
          FlutterError(
            code: "INVALID_ARGS",
            message: "Invalid image file path.",
            details: nil
          )
        )
        return
      }
      Task {
        do {
          let session = LanguageModelSession()
          let response = try await session.respond {
            prompt
            Attachment(fileUrl)
          }
          DispatchQueue.main.async {
            result(response.content)
          }
        } catch {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "APPLE_INTELLIGENCE_ERROR",
                message: "Apple Intelligence could not analyze this image (built-in safety guardrails block explicit artwork): \(error.localizedDescription)",
                details: nil
              )
            )
          }
        }
      }
      return
    }
    #endif
    let _ = isRegularNonSymlinkFile(path: imagePath)
    result(
      FlutterError(
        code: "UNAVAILABLE",
        message: "Apple Intelligence image analysis requires macOS 27 or later on an Apple Silicon Mac.",
        details: nil
      )
    )
  }
}
