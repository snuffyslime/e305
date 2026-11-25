package org.snuffyslime.e305

import android.graphics.Bitmap
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.genai.prompt.ImagePart
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.generateContentRequest

object GeminiNanoBridgeFactory {
    fun create(): GeminiNanoBridge = MlKitGeminiNanoBridge()
}

private class MlKitGeminiNanoBridge : GeminiNanoBridge {
    private val modelLock = Any()
    private var geminiModel: GenerativeModel? = null

    private fun getOrCreateGeminiModel(): GenerativeModel {
        synchronized(modelLock) {
            val existing = geminiModel
            if (existing != null) return existing
            val created = Generation.getClient()
            geminiModel = created
            return created
        }
    }

    override suspend fun checkStatus(): String {
        return try {
            when (getOrCreateGeminiModel().checkStatus()) {
                FeatureStatus.AVAILABLE -> "available"
                FeatureStatus.DOWNLOADABLE -> "downloadable"
                FeatureStatus.DOWNLOADING -> "downloading"
                FeatureStatus.UNAVAILABLE -> "unavailable"
                else -> "unavailable"
            }
        } catch (_: Throwable) {
            "unavailable"
        }
    }

    override suspend fun download(): Pair<String, String>? {
        return try {
            val model = getOrCreateGeminiModel()
            val status = model.checkStatus()
            if (status == FeatureStatus.AVAILABLE) {
                return null
            }
            if (status == FeatureStatus.UNAVAILABLE) {
                return "UNAVAILABLE" to "Gemini Nano is not supported on this Android device."
            }
            var failureMessage: String? = null
            model.download().collect { downloadStatus ->
                if (downloadStatus is DownloadStatus.DownloadFailed) {
                    failureMessage = downloadStatus.e.message ?: "Gemini Nano download failed."
                }
            }
            val failure = failureMessage
            if (failure != null) {
                "DOWNLOAD_FAILED" to failure
            } else {
                null
            }
        } catch (t: Throwable) {
            "DOWNLOAD_FAILED" to (t.message ?: "Failed to download Gemini Nano.")
        }
    }

    override suspend fun analyze(
        bitmap: Bitmap,
        prompt: String,
    ): Pair<String?, Pair<String, String>?> {
        return try {
            val model = getOrCreateGeminiModel()
            val status = model.checkStatus()
            if (status != FeatureStatus.AVAILABLE) {
                val reason = when (status) {
                    FeatureStatus.DOWNLOADABLE ->
                        "Gemini Nano is downloadable on this device. Open Settings → AI Auto-Tagging to download it first."
                    FeatureStatus.DOWNLOADING ->
                        "Gemini Nano is still downloading on this device. Try again in a moment."
                    else ->
                        "Gemini Nano is unavailable on this Android device."
                }
                return null to ("UNAVAILABLE" to reason)
            }

            val request = generateContentRequest(
                ImagePart(bitmap),
                TextPart(prompt),
            ) {
                temperature = 0.2f
                maxOutputTokens = 256
            }
            val response = model.generateContent(request)
            val text = response.candidates.firstOrNull()?.text?.trim().orEmpty()
            if (text.isEmpty()) {
                null to (
                    "SAFETY_OR_EMPTY" to
                        "Gemini Nano returned an empty response (likely blocked by built-in safety filters)."
                )
            } else {
                text to null
            }
        } catch (t: Throwable) {
            null to (
                "GEMINI_NANO_ERROR" to
                    (t.message ?: "Gemini Nano failed to analyze this image.")
            )
        }
    }

    override fun close() {
        synchronized(modelLock) {
            try {
                geminiModel?.close()
            } catch (_: Throwable) {
                // Ignore close failures.
            }
            geminiModel = null
        }
    }
}
