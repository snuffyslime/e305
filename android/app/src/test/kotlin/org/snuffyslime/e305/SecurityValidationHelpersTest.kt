package org.snuffyslime.e305

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class SecurityValidationHelpersTest {
    @Test
    fun hasValidImageMagicBytes_acceptsSupportedImagesAndRejectsNonImages() {
        val png = byteArrayOf(
            0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0, 0, 0, 0,
        )
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0xE0.toByte())
        val gif = "GIF89a......".toByteArray()
        val webp = "RIFF1234WEBP".toByteArray()
        val bmp = byteArrayOf(0x42, 0x4D, 0, 0)
        val heic = byteArrayOf(0, 0, 0, 24) + "ftypheic".toByteArray()
        val avif = byteArrayOf(0, 0, 0, 24) + "ftypavif".toByteArray()

        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(png))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(jpeg))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(gif))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(webp))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(bmp))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(heic))
        assertTrue(SecurityValidationHelpers.hasValidImageMagicBytes(avif))

        val html = "<html><script>".toByteArray()
        val elf = byteArrayOf(0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0)
        val zip = byteArrayOf(0x50, 0x4B, 0x03, 0x04, 0, 0, 0, 0)
        assertFalse(SecurityValidationHelpers.hasValidImageMagicBytes(html))
        assertFalse(SecurityValidationHelpers.hasValidImageMagicBytes(elf))
        assertFalse(SecurityValidationHelpers.hasValidImageMagicBytes(zip))
        assertFalse(SecurityValidationHelpers.hasValidImageMagicBytes(ByteArray(0)))
    }

    @Test
    fun filterOpenSection_allowsOnlyKnownSections() {
        assertEquals(
            FollowedTagsNotificationHelper.SECTION_FOLLOWED_TAGS,
            SecurityValidationHelpers.filterOpenSection(
                FollowedTagsNotificationHelper.SECTION_FOLLOWED_TAGS,
            ),
        )
        assertNull(SecurityValidationHelpers.filterOpenSection("admin_secret"))
        assertNull(SecurityValidationHelpers.filterOpenSection(null))
    }

    @Test
    fun isBlockedSensitiveFile_blocksDatabasesSharedPrefsAndXml() {
        val tempDir = Files.createTempDirectory("e305_kt_sec_").toFile()
        try {
            val sharedPrefs = File(tempDir, "shared_prefs/FlutterSharedPreferences.xml")
            val dbDir = File(tempDir, "databases/app.db")
            val sqliteFile = File(tempDir, "followed_tags.sqlite")
            val sqliteWal = File(tempDir, "followed_tags.sqlite-wal")
            val safeImg = File(tempDir, "shared_media/post_123.png")

            assertTrue(SecurityValidationHelpers.isBlockedSensitiveFile(sharedPrefs))
            assertTrue(SecurityValidationHelpers.isBlockedSensitiveFile(dbDir))
            assertTrue(SecurityValidationHelpers.isBlockedSensitiveFile(sqliteFile))
            assertTrue(SecurityValidationHelpers.isBlockedSensitiveFile(sqliteWal))
            assertFalse(SecurityValidationHelpers.isBlockedSensitiveFile(safeImg))
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun isRegularNonSymlinkFileInside_rejectsSymlinksAndOutsideFiles() {
        val tempDir = Files.createTempDirectory("e305_kt_link_").toFile()
        try {
            val root = File(tempDir, "files").apply { mkdirs() }
            val outside = File(tempDir, "outside.onnx").apply { writeText("bad") }
            val inside = File(root, "hf/model.onnx").apply {
                parentFile?.mkdirs()
                writeText("ok")
            }
            val link = File(root, "escape.onnx")
            Files.createSymbolicLink(link.toPath(), outside.toPath())

            assertTrue(
                SecurityValidationHelpers.isRegularNonSymlinkFileInside(inside, listOf(root)),
            )
            assertFalse(
                SecurityValidationHelpers.isRegularNonSymlinkFileInside(outside, listOf(root)),
            )
            assertFalse(
                SecurityValidationHelpers.isRegularNonSymlinkFileInside(link, listOf(root)),
            )
        } finally {
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun secureStorageValidation_checksKeyLengthAndGcmPayload() {
        assertTrue(SecureStorageChannelHandler.isValidKey("account.1.apiKey"))
        assertFalse(SecureStorageChannelHandler.isValidKey(""))
        assertFalse(SecureStorageChannelHandler.isValidKey("   "))
        assertFalse(SecureStorageChannelHandler.isValidKey("a".repeat(257)))

        assertTrue(
            SecureStorageChannelHandler.isValidCipherPayload(ByteArray(12), ByteArray(17)),
        )
        // Empty plaintext encrypts to a 16-byte GCM authentication tag and must round-trip cleanly.
        assertTrue(
            SecureStorageChannelHandler.isValidCipherPayload(ByteArray(12), ByteArray(16)),
        )
        assertFalse(
            SecureStorageChannelHandler.isValidCipherPayload(ByteArray(11), ByteArray(17)),
        )
        assertFalse(
            SecureStorageChannelHandler.isValidCipherPayload(ByteArray(12), ByteArray(15)),
        )
    }
}
