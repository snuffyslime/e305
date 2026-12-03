import CoreGraphics
import Flutter
import Foundation
import ImageIO
import UIKit

#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(onnxruntime_objc)
import onnxruntime_objc
#endif

/// Native iOS bridge for on-device AI auto-tagging:
///  - Apple Intelligence multimodal image tagging (iOS 27+ FoundationModels Attachment API)
///  - Local HuggingFace ONNX e621 tagger models via ONNX Runtime (`onnxruntime-objc`)
final class AiTaggerChannelHandler {
  static let channelName = "org.snuffyslime.e305/ai_tagger"

  private static let onnxQueue = DispatchQueue(
    label: "org.snuffyslime.e305.onnx_tagger",
    qos: .userInitiated
  )
  private static var memoryObserverRegistered = false

  #if canImport(onnxruntime_objc)
  private static var ortEnv: ORTEnv?
  private static var cachedSessionPath: String?
  private static var cachedSession: ORTSession?
  #endif

  static func register(with messenger: FlutterBinaryMessenger) {
    registerMemoryWarningObserverIfNeeded()
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isOnnxSupported":
        #if canImport(onnxruntime_objc)
        result(true)
        #else
        result(false)
        #endif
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
      case "runOnnxTagger":
        handleRunOnnxTagger(call: call, result: result)
      case "unloadOnnxModel":
        unloadOnnxModel(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func registerMemoryWarningObserverIfNeeded() {
    guard !memoryObserverRegistered else { return }
    memoryObserverRegistered = true
    NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification,
      object: nil,
      queue: nil
    ) { _ in
      #if canImport(onnxruntime_objc)
      onnxQueue.async {
        cachedSession = nil
        cachedSessionPath = nil
      }
      #endif
    }
  }

  private static func checkAvailability() -> String {
    #if canImport(FoundationModels)
    #if E305_APPLE_MULTIMODAL_FOUNDATION_MODELS
    if #available(iOS 27.0, *) {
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
    if #available(iOS 26.0, *) {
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

  private static func isRegularNonSymlinkFileInAppStorage(path: String) -> URL? {
    guard let resolvedUrl = isRegularNonSymlinkFile(path: path) else {
      return nil
    }
    let resolvedPath = resolvedUrl.standardizedFileURL.path
    let fm = FileManager.default
    var allowedRoots: [URL] = [fm.temporaryDirectory]
    for dir in [
      FileManager.SearchPathDirectory.applicationSupportDirectory,
      FileManager.SearchPathDirectory.documentDirectory,
      FileManager.SearchPathDirectory.cachesDirectory,
    ] {
      allowedRoots.append(contentsOf: fm.urls(for: dir, in: .userDomainMask))
    }
    for root in allowedRoots {
      let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
      let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
      if resolvedPath.hasPrefix(prefix) {
        return resolvedUrl
      }
    }
    return nil
  }

  private static func analyzeImage(
    imagePath: String,
    prompt: String,
    result: @escaping FlutterResult
  ) {
    #if canImport(FoundationModels) && E305_APPLE_MULTIMODAL_FOUNDATION_MODELS
    if #available(iOS 27.0, *) {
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
        message: "Apple Intelligence image analysis requires iOS 27 or later on an Apple Intelligence-capable device.",
        details: nil
      )
    )
  }

  private static func unloadOnnxModel(result: @escaping FlutterResult) {
    #if canImport(onnxruntime_objc)
    onnxQueue.async {
      cachedSession = nil
      cachedSessionPath = nil
      DispatchQueue.main.async {
        result(nil)
      }
    }
    #else
    result(nil)
    #endif
  }

  private static func handleRunOnnxTagger(
    call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard
      let args = call.arguments as? [String: Any],
      let modelPath = args["modelPath"] as? String, !modelPath.isEmpty,
      let imagePath = args["imagePath"] as? String, !imagePath.isEmpty
    else {
      result(
        FlutterError(
          code: "INVALID_ARGS",
          message: "Missing modelPath or imagePath.",
          details: nil
        )
      )
      return
    }

    #if canImport(onnxruntime_objc)
    let requestedInputSize = (args["inputSize"] as? NSNumber)?.intValue ?? 0
    let requestedLayout = ((args["layout"] as? String) ?? "auto")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let colorOrder = ((args["colorOrder"] as? String) ?? "BGR")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .uppercased()
    let normalization = ((args["normalization"] as? String) ?? "range_0_255")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let meanList = (args["mean"] as? [NSNumber])?.map { $0.floatValue }
    let stdList = (args["std"] as? [NSNumber])?.map { $0.floatValue }
    let padColor = ((args["padColor"] as? String) ?? "white")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let forceSigmoid = (args["applySigmoid"] as? Bool) ?? false
    let threshold = (args["threshold"] as? NSNumber)?.floatValue ?? 0.35
    let maxTags = max(1, (args["maxTags"] as? NSNumber)?.intValue ?? 50)
    let alwaysIncludeCount = max(0, (args["alwaysIncludeCount"] as? NSNumber)?.intValue ?? 4)

    onnxQueue.async {
      guard let modelUrl = isRegularNonSymlinkFileInAppStorage(path: modelPath) else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "MODEL_NOT_FOUND",
              message: "ONNX model file not found or outside app storage.",
              details: nil
            )
          )
        }
        return
      }
      guard let imageUrl = isRegularNonSymlinkFile(path: imagePath) else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "INVALID_IMAGE",
              message: "Invalid image file path.",
              details: nil
            )
          )
        }
        return
      }

      do {
        let session = try getOrCreateSession(modelPath: modelUrl.path)
        let targetSize = requestedInputSize > 0 ? requestedInputSize : 448
        let rgbaBytes = try decodeAndLetterboxRgba(
          imageUrl: imageUrl,
          targetWidth: targetSize,
          targetHeight: targetSize,
          padColor: padColor
        )

        let scores = try executeOnnxInference(
          session: session,
          rgbaBytes: rgbaBytes,
          width: targetSize,
          height: targetSize,
          requestedLayout: requestedLayout,
          isBgr: colorOrder == "BGR",
          normalization: normalization,
          mean: meanList,
          std: stdList
        )

        let payload = postprocessScores(
          scores: scores,
          forceSigmoid: forceSigmoid,
          threshold: threshold,
          maxTags: maxTags,
          alwaysIncludeCount: alwaysIncludeCount
        )
        DispatchQueue.main.async {
          result(payload)
        }
      } catch let err as NSError {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "ONNX_ERROR",
              message: err.localizedDescription.isEmpty
                ? "Failed to run local ONNX tagger model."
                : err.localizedDescription,
              details: nil
            )
          )
        }
      }
    }
    #else
    let _ = isRegularNonSymlinkFile(path: imagePath)
    result(
      FlutterError(
        code: "UNAVAILABLE",
        message: "Local ONNX tagger is unavailable because onnxruntime-objc is not linked in this iOS build.",
        details: nil
      )
    )
    #endif
  }

  #if canImport(onnxruntime_objc)
  private static func getOrCreateSession(modelPath: String) throws -> ORTSession {
    if let existing = cachedSession, cachedSessionPath == modelPath {
      return existing
    }
    cachedSession = nil
    cachedSessionPath = nil

    let env: ORTEnv
    if let existingEnv = ortEnv {
      env = existingEnv
    } else {
      let createdEnv = try ORTEnv(loggingLevel: .warning)
      ortEnv = createdEnv
      env = createdEnv
    }

    let options = try ORTSessionOptions()
    let cores = Int32(min(max(ProcessInfo.processInfo.processorCount, 2), 4))
    try options.setIntraOpNumThreads(cores)
    try options.setGraphOptimizationLevel(.all)

    let session = try ORTSession(
      env: env,
      modelPath: modelPath,
      sessionOptions: options
    )
    cachedSession = session
    cachedSessionPath = modelPath
    return session
  }

  private static func decodeAndLetterboxRgba(
    imageUrl: URL,
    targetWidth: Int,
    targetHeight: Int,
    padColor: String
  ) throws -> [UInt8] {
    let maxDecodeSide = max(targetWidth, targetHeight) * 2
    let cgImage: CGImage
    if let source = CGImageSourceCreateWithURL(imageUrl as CFURL, nil) {
      let thumbnailOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxDecodeSide,
      ]
      if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) {
        cgImage = thumb
      } else if let full = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        cgImage = full
      } else if let uiImage = UIImage(contentsOfFile: imageUrl.path), let fallback = uiImage.cgImage {
        cgImage = fallback
      } else {
        throw makeOnnxError("Could not decode image file.")
      }
    } else if let uiImage = UIImage(contentsOfFile: imageUrl.path), let fallback = uiImage.cgImage {
      cgImage = fallback
    } else {
      throw makeOnnxError("Could not decode image file.")
    }

    let srcWidth = cgImage.width
    let srcHeight = cgImage.height
    guard srcWidth > 0, srcHeight > 0 else {
      throw makeOnnxError("Decoded image has invalid dimensions.")
    }

    let bytesPerPixel = 4
    let bytesPerRow = targetWidth * bytesPerPixel
    var rgba = [UInt8](repeating: 0, count: targetHeight * bytesPerRow)

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

    let drawn: Bool = rgba.withUnsafeMutableBytes { rawBuffer in
      guard let baseAddress = rawBuffer.baseAddress,
            let context = CGContext(
              data: baseAddress,
              width: targetWidth,
              height: targetHeight,
              bitsPerComponent: 8,
              bytesPerRow: bytesPerRow,
              space: colorSpace,
              bitmapInfo: bitmapInfo
            )
      else {
        return false
      }

      let (padR, padG, padB) = resolvePadRgb(padColor)
      context.setFillColor(red: padR, green: padG, blue: padB, alpha: 1.0)
      context.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))

      let scale = min(
        CGFloat(targetWidth) / CGFloat(srcWidth),
        CGFloat(targetHeight) / CGFloat(srcHeight)
      )
      let drawW = CGFloat(srcWidth) * scale
      let drawH = CGFloat(srcHeight) * scale
      let left = (CGFloat(targetWidth) - drawW) / 2.0
      let bottom = (CGFloat(targetHeight) - drawH) / 2.0

      context.interpolationQuality = .high
      context.draw(cgImage, in: CGRect(x: left, y: bottom, width: drawW, height: drawH))
      return true
    }

    guard drawn else {
      throw makeOnnxError("Failed to create CoreGraphics bitmap context for ONNX preprocessing.")
    }
    return rgba
  }

  private static func resolvePadRgb(_ padColor: String) -> (CGFloat, CGFloat, CGFloat) {
    switch padColor {
    case "black":
      return (0.0, 0.0, 0.0)
    case "gray", "grey":
      return (128.0 / 255.0, 128.0 / 255.0, 128.0 / 255.0)
    default:
      return (1.0, 1.0, 1.0)
    }
  }

  private static func buildInputFloatArray(
    rgba: [UInt8],
    width: Int,
    height: Int,
    isNchw: Bool,
    isBgr: Bool,
    normalization: String,
    mean: [Float]?,
    std: [Float]?
  ) -> [Float] {
    let count = width * height
    var out = [Float](repeating: 0, count: count * 3)

    let imagenetMean: [Float] = [0.485, 0.456, 0.406]
    let imagenetStd: [Float] = [0.229, 0.224, 0.225]
    let effMean = (mean != nil && mean!.count == 3) ? mean! : imagenetMean
    let effStd = (std != nil && std!.count == 3) ? std! : imagenetStd
    let m0 = effMean[0]
    let m1 = effMean[1]
    let m2 = effMean[2]
    let s0 = effStd[0]
    let s1 = effStd[1]
    let s2 = effStd[2]

    for i in 0..<count {
      let p = i * 4
      let rRaw = Float(rgba[p])
      let gRaw = Float(rgba[p + 1])
      let bRaw = Float(rgba[p + 2])

      var c0 = isBgr ? bRaw : rRaw
      var c1 = gRaw
      var c2 = isBgr ? rRaw : bRaw

      switch normalization {
      case "range_0_1":
        c0 /= 255.0
        c1 /= 255.0
        c2 /= 255.0
      case "range_-1_1":
        c0 = (c0 / 127.5) - 1.0
        c1 = (c1 / 127.5) - 1.0
        c2 = (c2 / 127.5) - 1.0
      case "mean_std":
        c0 = ((c0 / 255.0) - m0) / s0
        c1 = ((c1 / 255.0) - m1) / s1
        c2 = ((c2 / 255.0) - m2) / s2
      default:
        // range_0_255 (WD14 / Z3D-E621-ConvNeXt default)
        break
      }

      if isNchw {
        out[i] = c0
        out[count + i] = c1
        out[2 * count + i] = c2
      } else {
        let base = i * 3
        out[base] = c0
        out[base + 1] = c1
        out[base + 2] = c2
      }
    }

    return out
  }

  private static func executeOnnxInference(
    session: ORTSession,
    rgbaBytes: [UInt8],
    width: Int,
    height: Int,
    requestedLayout: String,
    isBgr: Bool,
    normalization: String,
    mean: [Float]?,
    std: [Float]?
  ) throws -> [Float] {
    let inputNames = try session.inputNames()
    guard let primaryInputName = inputNames.first else {
      throw makeOnnxError("ONNX model exposes no input tensor.")
    }
    let outputNames = try session.outputNames()
    guard let preferredOutput = outputNames.contains("refined_predictions")
      ? "refined_predictions"
      : outputNames.first
    else {
      throw makeOnnxError("ONNX model exposes no output tensor.")
    }

    let layoutsToTry: [Bool]
    switch requestedLayout {
    case "nchw":
      layoutsToTry = [true]
    case "nhwc":
      layoutsToTry = [false]
    default:
      // Auto mode: try NHWC first (WD14 / Z3D default), then fall back to NCHW if shape mismatches.
      layoutsToTry = [false, true]
    }

    var lastError: Error?
    for isNchw in layoutsToTry {
      let floatValues = buildInputFloatArray(
        rgba: rgbaBytes,
        width: width,
        height: height,
        isNchw: isNchw,
        isBgr: isBgr,
        normalization: normalization,
        mean: mean,
        std: std
      )
      let shape: [NSNumber] = isNchw
        ? [1, 3, NSNumber(value: height), NSNumber(value: width)]
        : [1, NSNumber(value: height), NSNumber(value: width), 3]

      let rawData = floatValues.withUnsafeBufferPointer { buffer -> Data in
        guard let base = buffer.baseAddress else { return Data() }
        return Data(bytes: base, count: buffer.count * MemoryLayout<Float>.stride)
      }
      let mutableData = NSMutableData(data: rawData)

      do {
        let inputTensor = try ORTValue(
          tensorData: mutableData,
          elementType: .float,
          shape: shape
        )
        let outputs = try session.run(
          withInputs: [primaryInputName: inputTensor],
          outputNames: Set([preferredOutput]),
          runOptions: nil
        )
        guard let outputTensor = outputs[preferredOutput] else {
          throw makeOnnxError("ONNX model returned no output for '\(preferredOutput)'.")
        }
        return try extractScores(from: outputTensor)
      } catch {
        lastError = error
      }
    }

    throw lastError ?? makeOnnxError("Failed to execute ONNX session.")
  }

  private static func extractScores(from outputTensor: ORTValue) throws -> [Float] {
    let typeInfo = try outputTensor.tensorTypeAndShapeInfo()
    let data = try outputTensor.tensorData()
    let shapeDims = typeInfo.shape.map { $0.intValue }

    // For batch outputs [1, N] or [B, N], take the first batch row N; for [N], take N.
    let labelCount: Int
    if shapeDims.count >= 2, let last = shapeDims.last, last > 0 {
      labelCount = last
    } else if let first = shapeDims.first, first > 0 {
      labelCount = first
    } else {
      labelCount = data.length / MemoryLayout<Float>.stride
    }

    guard labelCount > 0 else {
      throw makeOnnxError("ONNX model returned an empty output tensor.")
    }

    switch typeInfo.elementType {
    case .float:
      let available = data.length / MemoryLayout<Float>.stride
      let count = min(labelCount, available)
      let ptr = data.bytes.bindMemory(to: Float.self, capacity: count)
      return Array(UnsafeBufferPointer(start: ptr, count: count))

    case .double:
      let available = data.length / MemoryLayout<Double>.stride
      let count = min(labelCount, available)
      let ptr = data.bytes.bindMemory(to: Double.self, capacity: count)
      return (0..<count).map { Float(ptr[$0]) }

    @unknown default:
      // ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16 has raw value 10.
      if typeInfo.elementType.rawValue == 10 {
        let available = data.length / MemoryLayout<UInt16>.stride
        let count = min(labelCount, available)
        guard count > 0 else {
          throw makeOnnxError("ONNX model returned an empty float16 output tensor.")
        }
        let ptr = data.bytes.bindMemory(to: UInt16.self, capacity: count)
        return (0..<count).map { float16BitsToFloat(ptr[$0]) }
      }
      throw makeOnnxError("Unsupported ONNX output tensor element type (\(typeInfo.elementType.rawValue)).")
    }
  }

  private static func float16BitsToFloat(_ bits: UInt16) -> Float {
    let sign = UInt32(bits & 0x8000) << 16
    let exponent = Int((bits & 0x7C00) >> 10)
    let mantissa = UInt32(bits & 0x03FF)

    if exponent == 0 {
      if mantissa == 0 {
        return Float(bitPattern: sign)
      }
      // Subnormal half-precision value.
      var m = mantissa
      var e: Int = -14
      while (m & 0x0400) == 0 {
        m <<= 1
        e -= 1
      }
      m &= 0x03FF
      let expBits = UInt32(e + 127) << 23
      return Float(bitPattern: sign | expBits | (m << 13))
    } else if exponent == 31 {
      let expBits: UInt32 = 0x7F800000
      return Float(bitPattern: sign | expBits | (mantissa << 13))
    }

    let expBits = UInt32(exponent - 15 + 127) << 23
    return Float(bitPattern: sign | expBits | (mantissa << 13))
  }

  private static func postprocessScores(
    scores: [Float],
    forceSigmoid: Bool,
    threshold: Float,
    maxTags: Int,
    alwaysIncludeCount: Int
  ) -> [String: Any] {
    var needsSigmoid = forceSigmoid
    if !needsSigmoid {
      for v in scores {
        if v < -0.001 || v > 1.001 {
          needsSigmoid = true
          break
        }
      }
    }

    let probabilities: [Float]
    if needsSigmoid {
      probabilities = scores.map { raw in
        let clamped = max(-40.0, min(40.0, Double(raw)))
        return Float(1.0 / (1.0 + exp(-clamped)))
      }
    } else {
      probabilities = scores
    }

    var headEntries: [[String: Any]] = []
    var topEntries: [(Int, Float)] = []
    topEntries.reserveCapacity(min(probabilities.count, maxTags * 2))

    for i in 0..<probabilities.count {
      let score = probabilities[i]
      if i < alwaysIncludeCount {
        headEntries.append(["index": i, "score": Double(score)])
      }
      if score >= threshold {
        topEntries.append((i, score))
      }
    }

    topEntries.sort { $0.1 > $1.1 }
    let limited: [[String: Any]] = topEntries.prefix(maxTags).map { idx, score in
      ["index": idx, "score": Double(score)]
    }

    return [
      "matches": limited,
      "headScores": headEntries,
      "totalLabels": probabilities.count,
    ]
  }

  private static func makeOnnxError(_ message: String) -> NSError {
    NSError(
      domain: "org.snuffyslime.e305.onnx",
      code: -1,
      userInfo: [NSLocalizedDescriptionKey: message]
    )
  }
  #endif
}
