package org.snuffyslime.e305

import android.graphics.Bitmap

object GeminiNanoBridgeFactory {
    fun create(): GeminiNanoBridge = FossGeminiNanoBridge()
}

private class FossGeminiNanoBridge : GeminiNanoBridge {
    override suspend fun checkStatus(): String = "unavailable"

    override suspend fun download(): Pair<String, String> =
        "UNAVAILABLE" to
            "Gemini Nano (Google ML Kit) is not included in the FOSS build. Use a local ONNX model instead."

    override suspend fun analyze(
        bitmap: Bitmap,
        prompt: String,
    ): Pair<String?, Pair<String, String>?> =
        null to (
            "UNAVAILABLE" to
                "Gemini Nano (Google ML Kit) is not included in the FOSS build. Use a local ONNX model instead."
        )

    override fun close() {
        // No-op in FOSS flavor.
    }
}
