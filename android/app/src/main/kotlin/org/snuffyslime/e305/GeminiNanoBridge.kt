package org.snuffyslime.e305

import android.graphics.Bitmap

/**
 * Flavor-scoped bridge for Google ML Kit GenAI Prompt (Gemini Nano):
 *  - `full` flavor: links `com.google.mlkit:genai-prompt` for on-device Gemini Nano.
 *  - `foss` flavor: pure FOSS stub with zero proprietary Google SDK dependencies.
 */
interface GeminiNanoBridge {
    suspend fun checkStatus(): String

    /**
     * Downloads Gemini Nano if downloadable.
     * Returns `Pair(errorCode, errorMessage)` on failure, or `null` when ready (`"available"`).
     */
    suspend fun download(): Pair<String, String>?

    /**
     * Runs multimodal prompt inference on [bitmap].
     * Returns `Pair(resultText, null)` on success or `Pair(null, Pair(errorCode, errorMessage))` on failure.
     */
    suspend fun analyze(bitmap: Bitmap, prompt: String): Pair<String?, Pair<String, String>?>

    fun close()
}
