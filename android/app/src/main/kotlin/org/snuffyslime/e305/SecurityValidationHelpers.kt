package org.snuffyslime.e305

import java.io.File
import java.nio.charset.StandardCharsets
import java.nio.file.Files

object SecurityValidationHelpers {
    const val MAX_SHARED_IMAGE_BYTES = 50L * 1024L * 1024L
    const val MAX_PICKED_MEDIA_BYTES = 150L * 1024L * 1024L
    const val MAX_TEXT_READ_BYTES = 64 * 1024 * 1024
    const val MAX_SAF_TREE_DEPTH = 16
    const val MAX_SAF_TREE_ENTRIES = 20_000

    private val ALLOWED_OPEN_SECTIONS = setOf(
        FollowedTagsNotificationHelper.SECTION_FOLLOWED_TAGS,
    )

    private val BLOCKED_EXTENSIONS = setOf(
        ".sqlite",
        ".sqlite-wal",
        ".sqlite-shm",
        ".sqlite-journal",
        ".db",
        ".db-wal",
        ".db-shm",
        ".db-journal",
        ".xml",
    )

    private val BLOCKED_DIR_SEGMENTS = setOf(
        "shared_prefs",
        "databases",
    )

    private val ISO_BMFF_IMAGE_BRANDS = setOf(
        "avif",
        "avis",
        "heic",
        "heix",
        "hevc",
        "hevx",
        "mif1",
        "msf1",
    )

    private val ILLEGAL_SEGMENT_CHARS = Regex("""[\\/:*?"<>|\u0000-\u001F]+""")
    private val DOTS_ONLY = Regex("""^\.+$""")

    fun filterOpenSection(raw: String?): String? {
        return raw?.takeIf { it in ALLOWED_OPEN_SECTIONS }
    }

    fun sanitizeFileNameSegment(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed == "." || trimmed == "..") return ""
        val cleaned = trimmed.replace(ILLEGAL_SEGMENT_CHARS, "_").trim()
        if (cleaned.isEmpty() || cleaned == "." || cleaned == ".." || DOTS_ONLY.matches(cleaned)) {
            return ""
        }
        return cleaned
    }

    fun isBlockedSensitiveFile(file: File): Boolean {
        val canonical = try {
            file.canonicalFile
        } catch (_: Throwable) {
            return true
        }
        val lowerName = canonical.name.lowercase()
        if (BLOCKED_EXTENSIONS.any { lowerName.endsWith(it) }) {
            return true
        }
        var current: File? = canonical.parentFile
        while (current != null) {
            val seg = current.name.lowercase()
            if (seg in BLOCKED_DIR_SEGMENTS) {
                return true
            }
            current = current.parentFile
        }
        return false
    }

    fun isRegularNonSymlinkFileInside(file: File, allowedRoots: List<File>): Boolean {
        return try {
            if (Files.isSymbolicLink(file.toPath())) return false
            val canonical = file.canonicalFile
            if (!canonical.exists() || !canonical.isFile) return false
            val targetPath = canonical.toPath()
            allowedRoots.any { root ->
                val canonicalRoot = root.canonicalFile.toPath()
                targetPath.startsWith(canonicalRoot) && targetPath != canonicalRoot
            }
        } catch (_: Throwable) {
            false
        }
    }

    fun isRegularNonSymlinkFile(file: File): Boolean {
        return try {
            if (Files.isSymbolicLink(file.toPath())) return false
            val canonical = file.canonicalFile
            canonical.exists() && canonical.isFile
        } catch (_: Throwable) {
            false
        }
    }

    fun hasValidImageMagicBytes(header: ByteArray, length: Int = header.size): Boolean {
        if (length < 2 || header.size < length) return false

        // BMP: 42 4D
        if (header[0] == 0x42.toByte() && header[1] == 0x4D.toByte()) {
            return true
        }
        // JPEG: FF D8 FF
        if (length >= 3 &&
            header[0] == 0xFF.toByte() &&
            header[1] == 0xD8.toByte() &&
            header[2] == 0xFF.toByte()
        ) {
            return true
        }
        // GIF87a / GIF89a
        if (length >= 6) {
            val sig6 = String(header, 0, 6, StandardCharsets.US_ASCII)
            if (sig6 == "GIF87a" || sig6 == "GIF89a") return true
        }
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if (length >= 8 &&
            header[0] == 0x89.toByte() &&
            header[1] == 0x50.toByte() &&
            header[2] == 0x4E.toByte() &&
            header[3] == 0x47.toByte() &&
            header[4] == 0x0D.toByte() &&
            header[5] == 0x0A.toByte() &&
            header[6] == 0x1A.toByte() &&
            header[7] == 0x0A.toByte()
        ) {
            return true
        }
        // WEBP: RIFF....WEBP
        if (length >= 12) {
            val riff = String(header, 0, 4, StandardCharsets.US_ASCII)
            val webp = String(header, 8, 4, StandardCharsets.US_ASCII)
            if (riff == "RIFF" && webp == "WEBP") return true

            // ISO-BMFF HEIC / HEIF / AVIF: ....ftyp<brand>
            val ftyp = String(header, 4, 4, StandardCharsets.US_ASCII)
            val brand = String(header, 8, 4, StandardCharsets.US_ASCII).lowercase()
            if (ftyp == "ftyp" && brand in ISO_BMFF_IMAGE_BRANDS) return true
        }
        return false
    }
}
