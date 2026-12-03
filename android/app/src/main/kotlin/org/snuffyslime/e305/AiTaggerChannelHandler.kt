package org.snuffyslime.e305

import ai.onnxruntime.OnnxJavaType
import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import ai.onnxruntime.TensorInfo
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.nio.IntBuffer
import java.nio.LongBuffer
import java.nio.ShortBuffer
import java.util.concurrent.locks.ReentrantReadWriteLock
import kotlin.concurrent.write
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Native Android bridge for on-device AI auto-tagging:
 *  - Gemini Nano via ML Kit GenAI Prompt API (AICore)
 *  - Local HuggingFace ONNX e621 tagger models via ONNX Runtime Android
 */
class AiTaggerChannelHandler(
    context: Context,
) : MethodChannel.MethodCallHandler {
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val geminiBridge: GeminiNanoBridge = GeminiNanoBridgeFactory.create()

    private val onnxLock = ReentrantReadWriteLock()
    private var ortEnv: OrtEnvironment? = null
    private var cachedSessionPath: String? = null
    private var cachedSession: OrtSession? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isOnnxSupported" -> result.success(true)
            "checkAppleIntelligenceStatus" -> result.success("unavailable")
            "checkGeminiNanoStatus" -> handleCheckGeminiNanoStatus(result)
            "downloadGeminiNano" -> handleDownloadGeminiNano(result)
            "analyzeWithGeminiNano" -> {
                val imagePath = call.argument<String>("imagePath")
                val prompt = call.argument<String>("prompt")
                if (imagePath.isNullOrBlank() || prompt.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing imagePath or prompt.", null)
                    return
                }
                handleAnalyzeWithGeminiNano(imagePath, prompt, result)
            }

            "runOnnxTagger" -> handleRunOnnxTagger(call, result)
            "unloadOnnxModel" -> {
                scope.launch {
                    closeOnnxSession()
                    postSuccess(result, null)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun handleCheckGeminiNanoStatus(result: MethodChannel.Result) {
        scope.launch {
            postSuccess(result, geminiBridge.checkStatus())
        }
    }

    private fun handleDownloadGeminiNano(result: MethodChannel.Result) {
        scope.launch {
            val error = geminiBridge.download()
            if (error != null) {
                postError(result, error.first, error.second)
            } else {
                postSuccess(result, "available")
            }
        }
    }

    private fun handleAnalyzeWithGeminiNano(
        imagePath: String,
        prompt: String,
        result: MethodChannel.Result,
    ) {
        scope.launch {
            var bitmap: Bitmap? = null
            try {
                val imageFile = File(imagePath)
                if (!SecurityValidationHelpers.isRegularNonSymlinkFile(imageFile) ||
                    SecurityValidationHelpers.isBlockedSensitiveFile(imageFile)
                ) {
                    throw IllegalArgumentException("Invalid image file path for Gemini Nano.")
                }

                bitmap = decodeScaledBitmap(imageFile.canonicalPath, maxSide = 768)
                    ?: throw IllegalArgumentException("Could not decode image file for Gemini Nano.")

                val (text, error) = geminiBridge.analyze(bitmap, prompt)
                if (error != null) {
                    postError(result, error.first, error.second)
                } else if (text != null) {
                    postSuccess(result, text)
                } else {
                    postError(result, "GEMINI_NANO_ERROR", "Gemini Nano returned no output.")
                }
            } catch (t: Throwable) {
                postError(
                    result,
                    "GEMINI_NANO_ERROR",
                    t.message ?: "Gemini Nano failed to analyze this image.",
                )
            } finally {
                bitmap?.recycle()
            }
        }
    }

    private fun handleRunOnnxTagger(call: MethodCall, result: MethodChannel.Result) {
        val modelPath = call.argument<String>("modelPath")
        val imagePath = call.argument<String>("imagePath")
        if (modelPath.isNullOrBlank() || imagePath.isNullOrBlank()) {
            result.error("INVALID_ARGS", "Missing modelPath or imagePath.", null)
            return
        }

        val requestedInputSize = (call.argument<Number>("inputSize")?.toInt()) ?: 0
        val requestedLayout = call.argument<String>("layout") ?: "auto"
        val colorOrder = (call.argument<String>("colorOrder") ?: "BGR").uppercase()
        val normalization = call.argument<String>("normalization") ?: "range_0_255"
        val meanList = call.argument<List<Number>>("mean")?.map { it.toFloat() }
        val stdList = call.argument<List<Number>>("std")?.map { it.toFloat() }
        val padColorHex = call.argument<String>("padColor") ?: "white"
        val forceSigmoid = call.argument<Boolean>("applySigmoid") ?: false
        val threshold = (call.argument<Number>("threshold")?.toFloat()) ?: 0.35f
        val maxTags = (call.argument<Number>("maxTags")?.toInt()) ?: 50
        val alwaysIncludeCount = (call.argument<Number>("alwaysIncludeCount")?.toInt()) ?: 4

        scope.launch {
            var decoded: Bitmap? = null
            var squared: Bitmap? = null
            try {
                val modelFile = File(modelPath)
                val allowedModelRoots = listOfNotNull(
                    appContext.filesDir,
                    appContext.cacheDir,
                )
                if (!SecurityValidationHelpers.isRegularNonSymlinkFileInside(
                        modelFile,
                        allowedModelRoots,
                    )
                ) {
                    postError(
                        result,
                        "MODEL_NOT_FOUND",
                        "ONNX model file not found or outside app storage.",
                    )
                    return@launch
                }
                val imageFile = File(imagePath)
                if (!SecurityValidationHelpers.isRegularNonSymlinkFile(imageFile) ||
                    SecurityValidationHelpers.isBlockedSensitiveFile(imageFile)
                ) {
                    postError(
                        result,
                        "INVALID_IMAGE",
                        "Invalid image file path.",
                    )
                    return@launch
                }
                val canonicalModelPath = modelFile.canonicalPath
                val canonicalImagePath = imageFile.canonicalPath

                val padColorInt = if (padColorHex == "gray") Color.rgb(128, 128, 128) else Color.WHITE

                val scores = withOnnxSession(canonicalModelPath) { env, session ->
                    val primaryInputName = selectPrimaryInputName(session)
                        ?: throw IllegalStateException("ONNX model exposes no input tensor.")
                    val primaryInfo = session.inputInfo[primaryInputName]?.info as? TensorInfo
                    val rawShape = primaryInfo?.shape ?: longArrayOf(1, 448, 448, 3)

                    val patchSpec = detectPatchInputSpec(rawShape)
                    val isNchw: Boolean
                    val targetWidth: Int
                    val targetHeight: Int
                    if (patchSpec != null) {
                        // Patch-sequence models (e.g. RedRocket JTP-3 / SigLIP2 NaFlex ONNX)
                        // expect [1, numPatches, patchSize * patchSize * 3] plus an optional
                        // boolean/numeric `valid` mask of shape [1, numPatches].
                        isNchw = false
                        targetWidth = patchSpec.imageSize
                        targetHeight = patchSpec.imageSize
                    } else {
                        // Standard 4D image models (NCHW or NHWC).
                        isNchw = when (requestedLayout.lowercase()) {
                            "nchw" -> true
                            "nhwc" -> false
                            else -> rawShape.size == 4 && rawShape[1] == 3L && rawShape[3] != 3L
                        }
                        val modelH = if (rawShape.size == 4) {
                            val dim = if (isNchw) rawShape[2] else rawShape[1]
                            if (dim > 0L) {
                                if (dim > MAX_INPUT_DIMENSION.toLong()) {
                                    throw IllegalStateException(
                                        "ONNX model height $dim exceeds safe limit ($MAX_INPUT_DIMENSION).",
                                    )
                                }
                                dim.toInt()
                            } else 0
                        } else 0
                        val modelW = if (rawShape.size == 4) {
                            val dim = if (isNchw) rawShape[3] else rawShape[2]
                            if (dim > 0L) {
                                if (dim > MAX_INPUT_DIMENSION.toLong()) {
                                    throw IllegalStateException(
                                        "ONNX model width $dim exceeds safe limit ($MAX_INPUT_DIMENSION).",
                                    )
                                }
                                dim.toInt()
                            } else 0
                        } else 0

                        targetHeight = when {
                            modelH > 0 -> modelH
                            requestedInputSize > 0 -> requestedInputSize
                            else -> 448
                        }
                        targetWidth = when {
                            modelW > 0 -> modelW
                            requestedInputSize > 0 -> requestedInputSize
                            else -> 448
                        }
                    }
                    if (targetWidth <= 0 ||
                        targetHeight <= 0 ||
                        targetWidth > MAX_INPUT_DIMENSION ||
                        targetHeight > MAX_INPUT_DIMENSION
                    ) {
                        throw IllegalStateException(
                            "ONNX model input dimensions ${targetWidth}x$targetHeight exceed safe limit ($MAX_INPUT_DIMENSION).",
                        )
                    }

                    // Decode pre-scaled bitmap (2x supersampling) so large 4K/8K artwork never
                    // causes OOM, then recycle intermediate bitmaps immediately before inference.
                    val maxDecodeSide = max(targetWidth, targetHeight) * 2
                    val decodedBitmap = decodeScaledBitmap(canonicalImagePath, maxSide = maxDecodeSide)
                        ?: throw IllegalArgumentException("Could not decode image file.")
                    decoded = decodedBitmap
                    val squaredBitmap = resizeAndPadBitmap(decodedBitmap, targetWidth, targetHeight, padColorInt)
                    squared = squaredBitmap
                    decodedBitmap.recycle()
                    decoded = null

                    val pixels = IntArray(targetWidth * targetHeight)
                    squaredBitmap.getPixels(pixels, 0, targetWidth, 0, 0, targetWidth, targetHeight)
                    squaredBitmap.recycle()
                    squared = null

                    val tensorShape: LongArray
                    val floatArray: FloatArray
                    if (patchSpec != null) {
                        tensorShape = longArrayOf(
                            1L,
                            patchSpec.numPatches.toLong(),
                            patchSpec.patchDim.toLong(),
                        )
                        floatArray = buildPatchInputFloatArray(
                            pixels = pixels,
                            gridSize = patchSpec.gridSize,
                            patchSize = patchSpec.patchSize,
                            isBgr = colorOrder == "BGR",
                            normalization = normalization,
                            mean = meanList,
                            std = stdList,
                        )
                    } else {
                        tensorShape = if (isNchw) {
                            longArrayOf(1, 3, targetHeight.toLong(), targetWidth.toLong())
                        } else {
                            longArrayOf(1, targetHeight.toLong(), targetWidth.toLong(), 3)
                        }
                        floatArray = buildInputFloatArray(
                            pixels = pixels,
                            width = targetWidth,
                            height = targetHeight,
                            isNchw = isNchw,
                            isBgr = colorOrder == "BGR",
                            normalization = normalization,
                            mean = meanList,
                            std = stdList,
                        )
                    }

                    val inputFeed = LinkedHashMap<String, OnnxTensor>()
                    try {
                        inputFeed[primaryInputName] = createFloatOrHalfTensor(
                            env = env,
                            values = floatArray,
                            shape = tensorShape,
                            targetType = primaryInfo?.type ?: OnnxJavaType.FLOAT,
                        )

                        for (extraName in session.inputNames) {
                            if (extraName == primaryInputName) continue
                            val extraInfo = session.inputInfo[extraName]?.info as? TensorInfo
                            inputFeed[extraName] = createSecondaryInputTensor(
                                env = env,
                                name = extraName,
                                info = extraInfo,
                                numPatches = patchSpec?.numPatches,
                            )
                        }

                        val preferredOutput = if (session.outputNames.contains("refined_predictions")) {
                            "refined_predictions"
                        } else {
                            session.outputNames.firstOrNull()
                        }
                        val runResult = if (preferredOutput != null) {
                            session.run(inputFeed, setOf(preferredOutput))
                        } else {
                            session.run(inputFeed)
                        }
                        runResult.use { outputs ->
                            extractScores(outputs[0].value)
                        }
                    } finally {
                        for (tensor in inputFeed.values) {
                            try {
                                tensor.close()
                            } catch (_: Throwable) {
                                // Ignore cleanup errors.
                            }
                        }
                    }
                }

                // Auto-detect raw logits (values outside [0, 1]) and apply sigmoid when needed.
                var needsSigmoid = forceSigmoid
                if (!needsSigmoid) {
                    for (v in scores) {
                        if (v < -0.001f || v > 1.001f) {
                            needsSigmoid = true
                            break
                        }
                    }
                }

                val probabilities = FloatArray(scores.size)
                if (needsSigmoid) {
                    for (i in scores.indices) {
                        val x = scores[i].coerceIn(-40f, 40f)
                        probabilities[i] = (1.0 / (1.0 + exp(-x.toDouble()))).toFloat()
                    }
                } else {
                    System.arraycopy(scores, 0, probabilities, 0, scores.size)
                }

                val topEntries = ArrayList<Pair<Int, Float>>()
                val headEntries = ArrayList<Map<String, Any>>()
                for (i in probabilities.indices) {
                    val score = probabilities[i]
                    if (i < alwaysIncludeCount) {
                        headEntries.add(mapOf("index" to i, "score" to score.toDouble()))
                    }
                    if (score >= threshold) {
                        topEntries.add(i to score)
                    }
                }
                topEntries.sortByDescending { it.second }
                val limited = topEntries.take(maxTags).map { (idx, score) ->
                    mapOf("index" to idx, "score" to score.toDouble())
                }

                postSuccess(
                    result,
                    mapOf(
                        "matches" to limited,
                        "headScores" to headEntries,
                        "totalLabels" to probabilities.size,
                    ),
                )
            } catch (t: Throwable) {
                postError(
                    result,
                    "ONNX_ERROR",
                    t.message ?: "Failed to run local ONNX tagger model.",
                )
            } finally {
                squared?.recycle()
                decoded?.recycle()
            }
        }
    }

    private inline fun <T> withOnnxSession(
        modelPath: String,
        block: (OrtEnvironment, OrtSession) -> T,
    ): T {
        val readLock = onnxLock.readLock()
        val writeLock = onnxLock.writeLock()
        readLock.lock()
        var hasReadLock = true
        try {
            var env = ortEnv
            var session = cachedSession
            if (env == null || session == null || cachedSessionPath != modelPath) {
                readLock.unlock()
                hasReadLock = false
                writeLock.lock()
                try {
                    val resolvedEnv = ortEnv ?: OrtEnvironment.getEnvironment().also { ortEnv = it }
                    val existing = cachedSession
                    val resolvedSession = if (existing != null && cachedSessionPath == modelPath) {
                        existing
                    } else {
                        try {
                            existing?.close()
                        } catch (_: Throwable) {
                            // Ignore cleanup errors.
                        }
                        cachedSession = null
                        cachedSessionPath = null

                        val created = OrtSession.SessionOptions().use { options ->
                            val cores = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)
                            options.setIntraOpNumThreads(cores)
                            options.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
                            resolvedEnv.createSession(modelPath, options)
                        }
                        cachedSession = created
                        cachedSessionPath = modelPath
                        created
                    }
                    env = resolvedEnv
                    session = resolvedSession
                    // Atomically downgrade write lock to read lock before releasing write lock so
                    // closeOnnxSession() cannot close `session` before `block` executes.
                    readLock.lock()
                    hasReadLock = true
                } finally {
                    writeLock.unlock()
                }
            }
            return block(env!!, session!!)
        } finally {
            if (hasReadLock) {
                readLock.unlock()
            }
        }
    }

    private fun closeOnnxSession() {
        onnxLock.write {
            try {
                cachedSession?.close()
            } catch (_: Throwable) {
                // Ignore cleanup errors.
            }
            cachedSession = null
            cachedSessionPath = null
        }
    }

    fun unloadOnTrimMemory() {
        scope.launch {
            closeOnnxSession()
        }
    }

    private fun decodeScaledBitmap(path: String, maxSide: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        val rawW = bounds.outWidth
        val rawH = bounds.outHeight
        if (rawW <= 0 || rawH <= 0) return null

        var sample = 1
        while (max(rawW / sample, rawH / sample) > maxSide * 2) {
            sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = BitmapFactory.decodeFile(path, opts) ?: return null
        val largest = max(decoded.width, decoded.height)
        if (largest <= maxSide) return decoded

        val scale = maxSide.toFloat() / largest.toFloat()
        val targetW = max(1, (decoded.width * scale).toInt())
        val targetH = max(1, (decoded.height * scale).toInt())
        val scaled = Bitmap.createScaledBitmap(decoded, targetW, targetH, true)
        if (scaled !== decoded) decoded.recycle()
        return scaled
    }

    private fun resizeAndPadBitmap(
        source: Bitmap,
        targetW: Int,
        targetH: Int,
        padColor: Int,
    ): Bitmap {
        val out = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(padColor)
        val scale = min(
            targetW.toFloat() / source.width.toFloat(),
            targetH.toFloat() / source.height.toFloat(),
        )
        val drawW = source.width * scale
        val drawH = source.height * scale
        val left = (targetW - drawW) / 2f
        val top = (targetH - drawH) / 2f
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(source, null, RectF(left, top, left + drawW, top + drawH), paint)
        return out
    }

    private fun buildInputFloatArray(
        pixels: IntArray,
        width: Int,
        height: Int,
        isNchw: Boolean,
        isBgr: Boolean,
        normalization: String,
        mean: List<Float>?,
        std: List<Float>?,
    ): FloatArray {
        val count = width * height
        val out = FloatArray(count * 3)
        val useMeanStd =
            normalization == "mean_std" && mean != null && std != null && mean.size == 3 && std.size == 3
        val m0 = if (useMeanStd) mean!![0] else 0f
        val m1 = if (useMeanStd) mean!![1] else 0f
        val m2 = if (useMeanStd) mean!![2] else 0f
        val s0 = if (useMeanStd) std!![0] else 1f
        val s1 = if (useMeanStd) std!![1] else 1f
        val s2 = if (useMeanStd) std!![2] else 1f

        for (i in 0 until count) {
            val px = pixels[i]
            val rRaw = ((px shr 16) and 0xFF).toFloat()
            val gRaw = ((px shr 8) and 0xFF).toFloat()
            val bRaw = (px and 0xFF).toFloat()

            var c0 = if (isBgr) bRaw else rRaw
            var c1 = gRaw
            var c2 = if (isBgr) rRaw else bRaw

            when (normalization) {
                "range_0_1" -> {
                    c0 /= 255f
                    c1 /= 255f
                    c2 /= 255f
                }

                "range_-1_1" -> {
                    c0 = (c0 / 127.5f) - 1f
                    c1 = (c1 / 127.5f) - 1f
                    c2 = (c2 / 127.5f) - 1f
                }

                "mean_std" -> {
                    c0 = ((c0 / 255f) - m0) / s0
                    c1 = ((c1 / 255f) - m1) / s1
                    c2 = ((c2 / 255f) - m2) / s2
                }

                else -> {
                    // range_0_255 (WD14 / Z3D-E621-Convnext default)
                }
            }

            if (isNchw) {
                out[i] = c0
                out[count + i] = c1
                out[2 * count + i] = c2
            } else {
                val base = i * 3
                out[base] = c0
                out[base + 1] = c1
                out[base + 2] = c2
            }
        }
        return out
    }

    private data class PatchInputSpec(
        val numPatches: Int,
        val patchDim: Int,
        val gridSize: Int,
        val patchSize: Int,
    ) {
        val imageSize: Int get() = gridSize * patchSize
    }

    private fun selectPrimaryInputName(session: OrtSession): String? {
        val names = session.inputNames
        if (names.isEmpty()) return null
        for (name in names) {
            val info = session.inputInfo[name]?.info as? TensorInfo ?: continue
            val isFloat = info.type == OnnxJavaType.FLOAT ||
                info.type == OnnxJavaType.FLOAT16 ||
                info.type == OnnxJavaType.BFLOAT16 ||
                info.type == OnnxJavaType.DOUBLE
            if (isFloat && (info.shape.size == 4 || info.shape.size == 3)) {
                return name
            }
        }
        return names.firstOrNull()
    }

    private fun detectPatchInputSpec(shape: LongArray): PatchInputSpec? {
        if (shape.size != 3) return null
        val rawNumPatches = shape[1]
        val rawPatchDim = shape[2]
        if (rawNumPatches <= 0L ||
            rawPatchDim <= 0L ||
            rawPatchDim % 3L != 0L ||
            rawNumPatches > MAX_INPUT_TENSOR_ELEMENTS.toLong() ||
            rawPatchDim > MAX_INPUT_TENSOR_ELEMENTS.toLong() ||
            rawNumPatches > MAX_INPUT_TENSOR_ELEMENTS.toLong() / rawPatchDim
        ) {
            return null
        }
        val numPatches = rawNumPatches.toInt()
        val patchDim = rawPatchDim.toInt()
        val patchArea = patchDim / 3
        val patchSize = sqrt(patchArea.toDouble()).toInt()
        val gridSize = sqrt(numPatches.toDouble()).toInt()
        if (patchSize <= 0 || gridSize <= 0) return null
        if (patchSize * patchSize * 3 != patchDim || gridSize * gridSize != numPatches) {
            return null
        }
        if (gridSize > MAX_INPUT_DIMENSION / patchSize) {
            return null
        }
        return PatchInputSpec(
            numPatches = numPatches,
            patchDim = patchDim,
            gridSize = gridSize,
            patchSize = patchSize,
        )
    }

    private fun createFloatOrHalfTensor(
        env: OrtEnvironment,
        values: FloatArray,
        shape: LongArray,
        targetType: OnnxJavaType,
    ): OnnxTensor {
        if (targetType == OnnxJavaType.FLOAT16) {
            val halfs = ShortArray(values.size) { i -> floatToFloat16(values[i]) }
            return OnnxTensor.createTensor(
                env,
                ShortBuffer.wrap(halfs),
                shape,
                OnnxJavaType.FLOAT16,
            )
        }
        return OnnxTensor.createTensor(env, FloatBuffer.wrap(values), shape)
    }

    private fun createSecondaryInputTensor(
        env: OrtEnvironment,
        name: String,
        info: TensorInfo?,
        numPatches: Int?,
    ): OnnxTensor {
        val lower = name.lowercase()
        val isMaskInput = lower == "valid" ||
            lower.contains("mask") ||
            lower.contains("valid")
        if (!isMaskInput) {
            throw IllegalStateException(
                "Unsupported secondary ONNX input \"$name\" (${info?.type ?: "unknown"} ${info?.shape?.contentToString() ?: "[]"}).",
            )
        }

        val rawShape = info?.shape
        val resolvedShape = if (rawShape != null && rawShape.isNotEmpty()) {
            LongArray(rawShape.size) { idx ->
                val dim = rawShape[idx]
                when {
                    dim > 0 -> dim
                    idx == 0 -> 1L
                    idx == 1 && numPatches != null -> numPatches.toLong()
                    else -> 1L
                }
            }
        } else if (numPatches != null) {
            longArrayOf(1L, numPatches.toLong())
        } else {
            longArrayOf(1L)
        }

        val totalElements = checkedTensorElementCount(
            shape = resolvedShape,
            maxElements = MAX_MASK_TENSOR_ELEMENTS,
        )

        return when (info?.type ?: OnnxJavaType.BOOL) {
            OnnxJavaType.BOOL -> {
                val buf = ByteBuffer.allocateDirect(totalElements).order(ByteOrder.nativeOrder())
                for (i in 0 until totalElements) {
                    buf.put(1.toByte())
                }
                buf.rewind()
                OnnxTensor.createTensor(env, buf, resolvedShape, OnnxJavaType.BOOL)
            }

            OnnxJavaType.INT64 -> OnnxTensor.createTensor(
                env,
                LongBuffer.wrap(LongArray(totalElements) { 1L }),
                resolvedShape,
            )

            OnnxJavaType.INT32 -> OnnxTensor.createTensor(
                env,
                IntBuffer.wrap(IntArray(totalElements) { 1 }),
                resolvedShape,
            )

            OnnxJavaType.FLOAT -> OnnxTensor.createTensor(
                env,
                FloatBuffer.wrap(FloatArray(totalElements) { 1f }),
                resolvedShape,
            )

            OnnxJavaType.UINT8, OnnxJavaType.INT8 -> {
                val buf = ByteBuffer.allocateDirect(totalElements).order(ByteOrder.nativeOrder())
                for (i in 0 until totalElements) {
                    buf.put(1.toByte())
                }
                buf.rewind()
                OnnxTensor.createTensor(env, buf, resolvedShape, info!!.type)
            }

            else -> throw IllegalStateException(
                "Unsupported mask tensor type ${info?.type} for ONNX input \"$name\".",
            )
        }
    }

    private fun buildPatchInputFloatArray(
        pixels: IntArray,
        gridSize: Int,
        patchSize: Int,
        isBgr: Boolean,
        normalization: String,
        mean: List<Float>?,
        std: List<Float>?,
    ): FloatArray {
        val imageSize = gridSize * patchSize
        val numPatches = gridSize * gridSize
        val patchDim = patchSize * patchSize * 3
        val out = FloatArray(numPatches * patchDim)

        val useMeanStd =
            normalization == "mean_std" && mean != null && std != null && mean.size == 3 && std.size == 3
        val m0 = if (useMeanStd) mean!![0] else 0f
        val m1 = if (useMeanStd) mean!![1] else 0f
        val m2 = if (useMeanStd) mean!![2] else 0f
        val s0 = if (useMeanStd) std!![0] else 1f
        val s1 = if (useMeanStd) std!![1] else 1f
        val s2 = if (useMeanStd) std!![2] else 1f

        var outIdx = 0
        for (gy in 0 until gridSize) {
            val yOffset = gy * patchSize
            for (gx in 0 until gridSize) {
                val xOffset = gx * patchSize
                for (py in 0 until patchSize) {
                    val rowStart = (yOffset + py) * imageSize + xOffset
                    for (px in 0 until patchSize) {
                        val color = pixels[rowStart + px]
                        val rRaw = ((color shr 16) and 0xFF).toFloat()
                        val gRaw = ((color shr 8) and 0xFF).toFloat()
                        val bRaw = (color and 0xFF).toFloat()

                        var c0 = if (isBgr) bRaw else rRaw
                        var c1 = gRaw
                        var c2 = if (isBgr) rRaw else bRaw

                        when (normalization) {
                            "range_0_1" -> {
                                c0 /= 255f
                                c1 /= 255f
                                c2 /= 255f
                            }

                            "range_-1_1" -> {
                                c0 = (c0 / 127.5f) - 1f
                                c1 = (c1 / 127.5f) - 1f
                                c2 = (c2 / 127.5f) - 1f
                            }

                            "mean_std" -> {
                                c0 = ((c0 / 255f) - m0) / s0
                                c1 = ((c1 / 255f) - m1) / s1
                                c2 = ((c2 / 255f) - m2) / s2
                            }

                            else -> {
                                // range_0_255
                            }
                        }

                        out[outIdx++] = c0
                        out[outIdx++] = c1
                        out[outIdx++] = c2
                    }
                }
            }
        }
        return out
    }

    private fun floatToFloat16(value: Float): Short {
        val bits = java.lang.Float.floatToIntBits(value)
        val sign = (bits ushr 16) and 0x8000
        var exp = ((bits ushr 23) and 0xFF) - 127 + 15
        var mant = bits and 0x007FFFFF
        return when {
            exp <= 0 -> {
                if (exp < -10) sign.toShort()
                else {
                    mant = (mant or 0x00800000) ushr (1 - exp)
                    (sign or ((mant + 0x00001000) ushr 13)).toShort()
                }
            }

            exp >= 31 -> (sign or 0x7C00).toShort()
            else -> (sign or (exp shl 10) or ((mant + 0x00001000) ushr 13)).toShort()
        }
    }

    private fun extractScores(value: Any?): FloatArray {
        val scores = when (value) {
            is FloatArray -> value
            is Array<*> -> {
                val first = value.firstOrNull()
                if (first is FloatArray) first
                else throw IllegalStateException("Unexpected ONNX output tensor rank.")
            }

            else -> throw IllegalStateException("Unsupported ONNX output tensor type: ${value?.javaClass?.name}")
        }
        if (scores.isEmpty() || scores.size > MAX_OUTPUT_SCORES) {
            throw IllegalStateException(
                "ONNX output score count ${scores.size} is out of safe bounds (1..$MAX_OUTPUT_SCORES).",
            )
        }
        return scores
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    fun close() {
        scope.cancel()
        geminiBridge.close()
        closeOnnxSession()
        onnxLock.write {
            // OrtEnvironment.getEnvironment() returns a process-wide singleton; do not close it.
            ortEnv = null
        }
    }

    companion object {
        const val CHANNEL_NAME = "org.snuffyslime.e305/ai_tagger"
        const val MAX_INPUT_DIMENSION = 4096
        const val MAX_INPUT_TENSOR_ELEMENTS = MAX_INPUT_DIMENSION * MAX_INPUT_DIMENSION * 3
        const val MAX_MASK_TENSOR_ELEMENTS = 10_000_000
        const val MAX_OUTPUT_SCORES = 10_000_000
        const val MAX_TENSOR_RANK = 16

        internal fun checkedTensorElementCount(
            shape: LongArray,
            maxElements: Int,
        ): Int {
            if (shape.isEmpty() || shape.size > MAX_TENSOR_RANK) {
                throw IllegalStateException(
                    "ONNX tensor rank ${shape.size} is out of safe bounds (1..$MAX_TENSOR_RANK).",
                )
            }
            var total = 1L
            val limit = maxElements.toLong()
            for (dim in shape) {
                if (dim <= 0L || dim > limit) {
                    throw IllegalStateException(
                        "ONNX tensor dimension $dim exceeds safe limit ($maxElements).",
                    )
                }
                if (total > limit / dim) {
                    throw IllegalStateException(
                        "ONNX tensor element count overflows safe limit ($maxElements).",
                    )
                }
                total *= dim
            }
            return total.toInt()
        }
    }
}
