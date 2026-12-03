package org.snuffyslime.e305

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ComponentCallbacks2
import android.content.ComponentName
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.Display
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.charset.StandardCharsets
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class MainActivity : FlutterActivity() {
    private var followedSchedulerChannel: MethodChannel? = null
    private var networkStatusChannel: MethodChannel? = null
    private var shareInChannel: MethodChannel? = null
    private var backgroundDownloadsChannel: MethodChannel? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile
    private var lastNotifiedNetworkType: String? = null
    private var previousRefreshRate: Float? = null
    private var appliedRefreshRate: Float? = null
    private var isActivityResumed: Boolean = false
    private var pendingOpenSection: String? = null
    private var pendingSharedImagePath: String? = null
    private var shareInConsumedInitial = false
    private val pendingNotificationPermissionResults = mutableListOf<MethodChannel.Result>()
    private var pendingDirectoryPickerResult: MethodChannel.Result? = null
    private var pendingMediaFilePickerResult: MethodChannel.Result? = null
    private var pendingMediaFilesPickerResult: MethodChannel.Result? = null
    private var aiTaggerHandler: AiTaggerChannelHandler? = null
    private val storageExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractOpenSection(intent)?.let { pendingOpenSection = it }
        if (savedInstanceState == null) {
            handleShareInIntent(intent, fromNewIntent = false)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractOpenSection(intent)?.let { section ->
            val channel = followedSchedulerChannel
            if (channel != null) {
                channel.invokeMethod("openSection", section)
            } else {
                pendingOpenSection = section
            }
        }
        handleShareInIntent(intent, fromNewIntent = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TagSyncWorker.SCHEDULER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    val wifiOnly = call.argument<Boolean>("wifiOnly") ?: true
                    val initialDelayMinutes =
                        (call.argument<Number>("initialDelayMinutes")?.toLong()) ?: 60L
                    val replaceExisting = call.argument<Boolean>("replaceExisting") ?: false
                    TagSyncWorker.scheduleNightly(
                        context = applicationContext,
                        wifiOnly = wifiOnly,
                        initialDelayMinutes = initialDelayMinutes,
                        replaceExisting = replaceExisting,
                    )
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        val followedChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FollowedTagsSyncWorker.SCHEDULER_CHANNEL,
        )
        followedSchedulerChannel = followedChannel
        followedChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    val intervalMinutes =
                        (call.argument<Number>("intervalMinutes")?.toLong()) ?: 60L
                    val replaceExisting = call.argument<Boolean>("replaceExisting") ?: true
                    FollowedTagsNotificationHelper.ensureChannels(applicationContext)
                    FollowedTagsSyncWorker.schedulePeriodic(
                        context = applicationContext,
                        intervalMinutes = intervalMinutes,
                        replaceExisting = replaceExisting,
                    )
                    result.success(null)
                }

                "cancel" -> {
                    FollowedTagsSyncWorker.cancelPeriodic(applicationContext)
                    result.success(null)
                }

                "requestNotificationPermission" -> {
                    requestNotificationPermission(result)
                }

                "consumeInitialSection" -> {
                    val section = pendingOpenSection
                    pendingOpenSection = null
                    result.success(section)
                }

                else -> result.notImplemented()
            }
        }

        val netChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NETWORK_STATUS_CHANNEL,
        )
        networkStatusChannel = netChannel
        netChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getNetworkType" -> result.success(currentNetworkType())
                else -> result.notImplemented()
            }
        }
        registerNetworkObserver()

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickDirectory" -> launchDirectoryPicker(result)
                "pickMediaFile" -> launchMediaFilePicker(result)
                "pickMediaFiles" -> launchMediaFilesPicker(result)

                "writeTextFile" -> {
                    val treeUriStr = call.argument<String>("treeUri")
                    val fileName = call.argument<String>("fileName")
                    val content = call.argument<String>("content")
                    val mimeType = call.argument<String>("mimeType") ?: "application/json"
                    if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank() || content == null) {
                        result.error("INVALID_ARGS", "Missing treeUri, fileName, or content.", null)
                        return@setMethodCallHandler
                    }
                    runStorageAsync(result) {
                        writeTextFileToTree(treeUriStr, fileName, content, mimeType)
                    }
                }

                "readTextFile" -> {
                    val treeUriStr = call.argument<String>("treeUri")
                    val fileName = call.argument<String>("fileName")
                    if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing treeUri or fileName.", null)
                        return@setMethodCallHandler
                    }
                    runStorageAsync(result) {
                        readTextFileFromTree(treeUriStr, fileName)
                    }
                }

                "copyFileToTree" -> {
                    val treeUriStr = call.argument<String>("treeUri")
                    val sourcePath = call.argument<String>("sourcePath")
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (treeUriStr.isNullOrBlank() || sourcePath.isNullOrBlank() || fileName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing treeUri, sourcePath, or fileName.", null)
                        return@setMethodCallHandler
                    }
                    runStorageAsync(result) {
                        copyLocalFileToTree(treeUriStr, sourcePath, fileName, mimeType)
                    }
                }

                "listFilesInTree" -> {
                    val treeUriStr = call.argument<String>("treeUri")
                    if (treeUriStr.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing treeUri.", null)
                        return@setMethodCallHandler
                    }
                    runStorageAsync(result) {
                        listFilesInTree(treeUriStr)
                    }
                }

                "renameDocument" -> {
                    val treeUriStr = call.argument<String>("treeUri")
                    val documentUriStr = call.argument<String>("documentUri")
                    val currentName = call.argument<String>("currentName")
                    val newFileName = call.argument<String>("newFileName")
                    if (documentUriStr.isNullOrBlank() || newFileName.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing documentUri or newFileName.", null)
                        return@setMethodCallHandler
                    }
                    runStorageAsync(result) {
                        renameTreeDocument(treeUriStr, documentUriStr, currentName, newFileName)
                    }
                }

                else -> result.notImplemented()
            }
        }

        val taggerHandler = AiTaggerChannelHandler(applicationContext)
        aiTaggerHandler = taggerHandler
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AiTaggerChannelHandler.CHANNEL_NAME,
        ).setMethodCallHandler(taggerHandler)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_ICON_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setAppIcon" -> {
                    val targetAlias = call.argument<String>("androidAlias")
                    if (targetAlias.isNullOrBlank() || !LAUNCHER_ALIASES.contains(targetAlias)) {
                        result.error("INVALID_ICON", "Unknown Android launcher alias.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val pm = applicationContext.packageManager
                        // Enable target first so the launcher always keeps a valid MAIN activity.
                        pm.setComponentEnabledSetting(
                            ComponentName(applicationContext, targetAlias),
                            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                            PackageManager.DONT_KILL_APP,
                        )
                        for (alias in LAUNCHER_ALIASES) {
                            if (alias != targetAlias) {
                                pm.setComponentEnabledSetting(
                                    ComponentName(applicationContext, alias),
                                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP,
                                )
                            }
                        }
                        result.success(true)
                    } catch (t: Throwable) {
                        result.error("ICON_SWITCH_FAILED", t.message ?: "Failed to update app icon.", null)
                    }
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareText" -> {
                    val text = call.argument<String>("text")
                    val subject = call.argument<String>("subject")
                    if (text.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(launchShareText(text = text, subject = subject))
                }

                "shareFile" -> {
                    val filePath = call.argument<String>("filePath")
                        ?: call.argument<String>("path")
                    val mimeType = call.argument<String>("mimeType")
                    val subject = call.argument<String>("subject")
                    val text = call.argument<String>("text")
                    launchShareFileAsync(
                        filePath = filePath,
                        mimeType = mimeType,
                        subject = subject,
                        text = text,
                        result = result,
                    )
                }

                else -> result.notImplemented()
            }
        }

        SecureStorageChannelHandler.register(
            this,
            flutterEngine.dartExecutor.binaryMessenger,
        )

        val incomingShareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SHARE_IN_CHANNEL,
        )
        shareInChannel = incomingShareChannel
        incomingShareChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumePendingSharedImage" -> {
                    shareInConsumedInitial = true
                    val path = pendingSharedImagePath
                    pendingSharedImagePath = null
                    result.success(path)
                }

                else -> result.notImplemented()
            }
        }

        val downloadsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DownloadForegroundService.CHANNEL_NAME,
        )
        backgroundDownloadsChannel = downloadsChannel
        DownloadForegroundService.setCancelCallback { jobId ->
            runOnUiThread {
                backgroundDownloadsChannel?.invokeMethod(
                    "onCancelRequested",
                    mapOf("jobId" to jobId),
                )
            }
        }
        DownloadForegroundService.setTimeoutCallback { jobIds ->
            runOnUiThread {
                backgroundDownloadsChannel?.invokeMethod(
                    "onServiceTimeout",
                    mapOf("jobIds" to jobIds),
                )
            }
        }
        downloadsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "requestNotificationPermission" -> {
                    requestNotificationPermission(result)
                }

                "startJob" -> {
                    val jobId = call.argument<String>("jobId")
                    if (jobId.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing jobId.", null)
                        return@setMethodCallHandler
                    }
                    val kind = call.argument<String>("kind") ?: "post"
                    val title = call.argument<String>("title") ?: "Downloading…"
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val progress = call.argument<Number>("progress")?.toInt() ?: 0
                    val indeterminate = call.argument<Boolean>("indeterminate") ?: true
                    DownloadForegroundService.startJob(
                        context = applicationContext,
                        jobId = jobId,
                        kind = kind,
                        title = title,
                        subtitle = subtitle,
                        progress = progress,
                        indeterminate = indeterminate,
                    )
                    result.success(null)
                }

                "updateJob" -> {
                    val jobId = call.argument<String>("jobId")
                    if (jobId.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing jobId.", null)
                        return@setMethodCallHandler
                    }
                    val kind = call.argument<String>("kind") ?: "post"
                    val title = call.argument<String>("title") ?: "Downloading…"
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val progress = call.argument<Number>("progress")?.toInt() ?: 0
                    val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                    DownloadForegroundService.updateJob(
                        context = applicationContext,
                        jobId = jobId,
                        kind = kind,
                        title = title,
                        subtitle = subtitle,
                        progress = progress,
                        indeterminate = indeterminate,
                    )
                    result.success(null)
                }

                "finishJob" -> {
                    val jobId = call.argument<String>("jobId")
                    if (jobId.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing jobId.", null)
                        return@setMethodCallHandler
                    }
                    val title = call.argument<String>("title") ?: "Download finished"
                    val subtitle = call.argument<String>("subtitle") ?: ""
                    val success = call.argument<Boolean>("success") ?: true
                    val showResult = call.argument<Boolean>("showResult") ?: true
                    DownloadForegroundService.finishJob(
                        context = applicationContext,
                        jobId = jobId,
                        title = title,
                        subtitle = subtitle,
                        success = success,
                        showResult = showResult,
                    )
                    result.success(null)
                }

                "cancelJob" -> {
                    val jobId = call.argument<String>("jobId")
                    if (jobId.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing jobId.", null)
                        return@setMethodCallHandler
                    }
                    DownloadForegroundService.cancelJob(
                        context = applicationContext,
                        jobId = jobId,
                    )
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        updatePreferredRefreshRate()
    }

    override fun onPause() {
        isActivityResumed = false
        restorePreferredRefreshRate()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && isActivityResumed) {
            updatePreferredRefreshRate()
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        unregisterNetworkObserver()
        clearPlatformChannels()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        @Suppress("DEPRECATION")
        val shouldUnload = level >= ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN ||
            level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW ||
            level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL
        if (shouldUnload) {
            aiTaggerHandler?.unloadOnTrimMemory()
        }
    }

    override fun onDestroy() {
        isActivityResumed = false
        restorePreferredRefreshRate()
        DownloadForegroundService.setCancelCallback(null)
        DownloadForegroundService.setTimeoutCallback(null)
        if (!isChangingConfigurations && !DownloadForegroundService.hasActiveJobs()) {
            DownloadForegroundService.cancelAllAndStop(this)
        }
        clearPlatformChannels()
        pendingNotificationPermissionResults.clear()
        unregisterNetworkObserver()
        aiTaggerHandler?.close()
        aiTaggerHandler = null
        storageExecutor.shutdown()
        super.onDestroy()
    }

    private fun clearPlatformChannels() {
        followedSchedulerChannel?.setMethodCallHandler(null)
        followedSchedulerChannel = null
        networkStatusChannel?.setMethodCallHandler(null)
        networkStatusChannel = null
        shareInChannel?.setMethodCallHandler(null)
        shareInChannel = null
        backgroundDownloadsChannel?.setMethodCallHandler(null)
        backgroundDownloadsChannel = null
    }

    private fun updatePreferredRefreshRate() {
        if (!isActivityResumed || isFinishing || isDestroyed ||
            isInMultiWindowMode || isInPictureInPictureMode
        ) {
            restorePreferredRefreshRate()
            return
        }
        val highestRate = highestSupportedRefreshRate()
        if (highestRate == null) {
            restorePreferredRefreshRate()
            return
        }
        val attributes = window.attributes
        if (attributes.preferredDisplayModeId != 0) {
            restorePreferredRefreshRate()
            return
        }
        if (attributes.preferredRefreshRate == highestRate) return
        if (appliedRefreshRate != attributes.preferredRefreshRate) {
            previousRefreshRate = attributes.preferredRefreshRate
        }
        attributes.preferredRefreshRate = highestRate
        window.attributes = attributes
        appliedRefreshRate = highestRate
    }

    private fun restorePreferredRefreshRate() {
        val previous = previousRefreshRate ?: return
        val applied = appliedRefreshRate
        previousRefreshRate = null
        appliedRefreshRate = null
        val attributes = window.attributes
        if (attributes.preferredRefreshRate != applied) return
        attributes.preferredRefreshRate = previous
        window.attributes = attributes
    }

    @Suppress("DEPRECATION")
    private fun highestSupportedRefreshRate(): Float? {
        if (isFinishing || isDestroyed) return null
        val display: Display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            this.display ?: return null
        } else {
            windowManager.defaultDisplay ?: return null
        }
        val current = display.mode
        val rates = display.supportedModes.asSequence()
            .filter {
                it.physicalWidth == current.physicalWidth &&
                    it.physicalHeight == current.physicalHeight
            }
            .map { it.refreshRate }
            .filter { it in 10f..1000f }
            .toList()
        val low = rates.minOrNull() ?: return null
        val high = rates.maxOrNull() ?: return null
        return if (high - low >= 0.5f) high else null
    }

    private fun runStorageAsync(result: MethodChannel.Result, block: () -> Any?) {
        try {
            storageExecutor.execute {
                try {
                    val value = block()
                    runOnUiThread { result.success(value) }
                } catch (t: Throwable) {
                    runOnUiThread {
                        result.error("STORAGE_ERROR", t.message ?: t.javaClass.simpleName, null)
                    }
                }
            }
        } catch (e: RejectedExecutionException) {
            result.error("STORAGE_SHUTDOWN", e.message ?: "Storage executor is shut down.", null)
        } catch (t: Throwable) {
            result.error("STORAGE_ERROR", t.message ?: t.javaClass.simpleName, null)
        }
    }

    private fun launchDirectoryPicker(result: MethodChannel.Result) {
        pendingDirectoryPickerResult?.success(null)
        pendingDirectoryPickerResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                )
            }
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_DIRECTORY_REQUEST_CODE)
        } catch (t: Throwable) {
            pendingDirectoryPickerResult = null
            result.error("PICKER_UNAVAILABLE", t.message ?: "Could not open folder picker.", null)
        }
    }

    private fun launchMediaFilePicker(result: MethodChannel.Result) {
        pendingMediaFilePickerResult?.success(null)
        pendingMediaFilePickerResult = result
        try {
            val intent = buildMediaPickerIntent(allowMultiple = false)
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_MEDIA_FILE_REQUEST_CODE)
        } catch (t: Throwable) {
            pendingMediaFilePickerResult = null
            result.error("PICKER_UNAVAILABLE", t.message ?: "Could not open file picker.", null)
        }
    }

    private fun launchMediaFilesPicker(result: MethodChannel.Result) {
        pendingMediaFilesPickerResult?.success(emptyList<Map<String, Any?>>())
        pendingMediaFilesPickerResult = result
        try {
            val intent = buildMediaPickerIntent(allowMultiple = true)
            @Suppress("DEPRECATION")
            startActivityForResult(intent, PICK_MEDIA_FILES_REQUEST_CODE)
        } catch (t: Throwable) {
            pendingMediaFilesPickerResult = null
            result.error("PICKER_UNAVAILABLE", t.message ?: "Could not open file picker.", null)
        }
    }

    private fun buildMediaPickerIntent(allowMultiple: Boolean): Intent {
        return Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "image/png",
                    "image/jpeg",
                    "image/gif",
                    "image/webp",
                    "video/webm",
                    "video/mp4",
                    "application/x-shockwave-flash",
                ),
            )
            if (allowMultiple) {
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    @Deprecated("Required for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == PICK_DIRECTORY_REQUEST_CODE) {
            val pending = pendingDirectoryPickerResult
            pendingDirectoryPickerResult = null
            if (resultCode != Activity.RESULT_OK) {
                pending?.success(null)
                return
            }
            val treeUri = data?.data
            if (treeUri == null) {
                pending?.success(null)
                return
            }
            try {
                val flags = (data.flags) and (
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                val takeFlags = if (flags != 0) {
                    flags
                } else {
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                        Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                }
                contentResolver.takePersistableUriPermission(treeUri, takeFlags)
            } catch (_: Throwable) {
                // Some providers may not support persistable flags; still return URI.
            }
            pending?.success(
                mapOf(
                    "uri" to treeUri.toString(),
                    "label" to formatTreeUriLabel(treeUri),
                ),
            )
            return
        }
        if (requestCode == PICK_MEDIA_FILE_REQUEST_CODE) {
            val pending = pendingMediaFilePickerResult
            pendingMediaFilePickerResult = null
            if (resultCode != Activity.RESULT_OK) {
                pending?.success(null)
                return
            }
            val fileUri = data?.data
            if (fileUri == null) {
                pending?.success(null)
                return
            }
            if (pending != null) {
                runStorageAsync(pending) {
                    copyPickedMediaToCache(fileUri, suffix = 0)
                }
            }
            return
        }
        if (requestCode == PICK_MEDIA_FILES_REQUEST_CODE) {
            val pending = pendingMediaFilesPickerResult
            pendingMediaFilesPickerResult = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending?.success(emptyList<Map<String, Any?>>())
                return
            }
            val uris = mutableListOf<Uri>()
            val clip = data.clipData
            if (clip != null && clip.itemCount > 0) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i)?.uri?.let { uris.add(it) }
                }
            } else {
                data.data?.let { uris.add(it) }
            }
            if (uris.isEmpty()) {
                pending?.success(emptyList<Map<String, Any?>>())
                return
            }
            if (pending != null) {
                runStorageAsync(pending) {
                    uris.mapIndexed { idx, uri ->
                        copyPickedMediaToCache(uri, suffix = idx)
                    }
                }
            }
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun copyPickedMediaToCache(uri: Uri, suffix: Int = 0): Map<String, Any?> {
        var displayName: String? = null
        var reportedSize: Long = -1L
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIdx >= 0) displayName = cursor.getString(nameIdx)
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    reportedSize = cursor.getLong(sizeIdx)
                }
            }
        }
        if (reportedSize > SecurityValidationHelpers.MAX_PICKED_MEDIA_BYTES) {
            throw IllegalArgumentException("Selected file exceeds the 150 MB upload limit.")
        }
        val mimeType = contentResolver.getType(uri)
        val fallbackName = "upload_${System.currentTimeMillis()}_$suffix"
        val cleanName = SecurityValidationHelpers.sanitizeFileNameSegment(
            displayName ?: fallbackName,
        ).ifEmpty { fallbackName }
        val picksDir = File(cacheDir, "upload_picks").apply { mkdirs() }
        // Keep cache clean by removing stale picks older than 24h.
        val cutoff = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
        picksDir.listFiles()?.forEach { old ->
            if (old.isFile && old.lastModified() < cutoff) {
                old.delete()
            }
        }
        val target = File(
            picksDir,
            "${System.currentTimeMillis()}_${suffix}_${UUID.randomUUID().toString().take(8)}_$cleanName",
        )
        if (target.canonicalFile.parentFile != picksDir.canonicalFile) {
            throw SecurityException("Blocked unsafe upload pick path.")
        }
        val input = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Could not open selected file.")
        var writtenBytes = 0L
        try {
            input.use { src ->
                FileOutputStream(target).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = src.read(buffer)
                        if (read <= 0) break
                        writtenBytes += read
                        if (writtenBytes > SecurityValidationHelpers.MAX_PICKED_MEDIA_BYTES) {
                            throw IllegalArgumentException("Selected file exceeds the 150 MB upload limit.")
                        }
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
        } catch (t: Throwable) {
            target.delete()
            throw t
        }
        val finalSize = if (writtenBytes > 0L) writtenBytes else reportedSize.coerceAtLeast(0L)
        return mapOf(
            "path" to target.absolutePath,
            "name" to cleanName,
            "size" to finalSize,
            "mimeType" to mimeType,
        )
    }

    private fun formatTreeUriLabel(treeUri: Uri): String {
        return try {
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            when {
                docId.startsWith("primary:") -> {
                    val rel = docId.removePrefix("primary:").trim('/')
                    if (rel.isEmpty()) "Internal Storage" else "Internal Storage/$rel"
                }

                docId.contains(':') -> {
                    val parts = docId.split(':', limit = 2)
                    val rel = parts[1].trim('/')
                    if (rel.isEmpty()) parts[0] else "${parts[0]}/$rel"
                }

                else -> docId
            }
        } catch (_: Throwable) {
            treeUri.lastPathSegment ?: treeUri.toString()
        }
    }

    private fun sanitizePathSegment(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed == "." || trimmed == "..") return ""
        val cleaned = trimmed
            .replace(Regex("""[\\/:*?"<>|\u0000-\u001F]+"""), "_")
            .trim()
        if (cleaned.isEmpty() || cleaned == "." || cleaned == ".." || Regex("""^\.+$""").matches(cleaned)) {
            return ""
        }
        return cleaned
    }

    private fun parseRelativePathSegments(fileName: String): Pair<List<String>, String> {
        val normalized = fileName.trim().replace('\\', '/')
        val rawSegments = normalized.split('/')
        val rawDirs = if (rawSegments.size > 1) rawSegments.subList(0, rawSegments.size - 1) else emptyList()
        val directories = rawDirs.mapNotNull { seg ->
            sanitizePathSegment(seg).takeIf { it.isNotEmpty() }
        }
        val leafName = sanitizePathSegment(rawSegments.lastOrNull().orEmpty())
        if (leafName.isEmpty()) {
            throw IllegalArgumentException("Invalid file name: \"$fileName\".")
        }
        return Pair(directories, leafName)
    }

    private fun buildRelativeName(directories: List<String>, leafName: String): String {
        return if (directories.isEmpty()) leafName else "${directories.joinToString("/")}/$leafName"
    }

    private fun findChildInParent(
        treeUri: Uri,
        parentDocId: String,
        displayName: String,
        expectDirectory: Boolean,
    ): Pair<String, Uri>? {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
                if (isDir != expectDirectory) continue
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                if (name == displayName && idIdx >= 0) {
                    val docId = cursor.getString(idIdx)
                    if (!docId.isNullOrBlank()) {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        return Pair(docId, docUri)
                    }
                }
            }
        }
        return null
    }

    private fun findDirectoryDocId(
        treeUri: Uri,
        directories: List<String>,
        createMissing: Boolean,
    ): String? {
        var currentDocId = DocumentsContract.getTreeDocumentId(treeUri)
        for (segment in directories) {
            val existing = findChildInParent(
                treeUri = treeUri,
                parentDocId = currentDocId,
                displayName = segment,
                expectDirectory = true,
            )
            if (existing != null) {
                currentDocId = existing.first
            } else if (!createMissing) {
                return null
            } else {
                val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, currentDocId)
                val createdDirUri = DocumentsContract.createDocument(
                    contentResolver,
                    parentDocUri,
                    DocumentsContract.Document.MIME_TYPE_DIR,
                    segment,
                ) ?: throw IllegalStateException("Could not create folder \"$segment\" in selected folder.")
                currentDocId = DocumentsContract.getDocumentId(createdDirUri)
            }
        }
        return currentDocId
    }

    private fun findChildDocumentUri(treeUri: Uri, fileName: String): Uri? {
        val (directories, leafName) = parseRelativePathSegments(fileName)
        val parentDocId = findDirectoryDocId(treeUri, directories, createMissing = false)
            ?: return null
        return findChildInParent(
            treeUri = treeUri,
            parentDocId = parentDocId,
            displayName = leafName,
            expectDirectory = false,
        )?.second
    }

    private fun getOrCreateChildDocument(
        treeUri: Uri,
        fileName: String,
        mimeType: String,
    ): Pair<Uri, String> {
        val (directories, leafName) = parseRelativePathSegments(fileName)
        val parentDocId = findDirectoryDocId(treeUri, directories, createMissing = true)!!
        findChildInParent(
            treeUri = treeUri,
            parentDocId = parentDocId,
            displayName = leafName,
            expectDirectory = false,
        )?.let { existing ->
            val actualLeaf = queryDisplayName(existing.second) ?: leafName
            return Pair(existing.second, buildRelativeName(directories, actualLeaf))
        }
        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
        val createdUri = DocumentsContract.createDocument(
            contentResolver,
            parentDocUri,
            mimeType,
            leafName,
        ) ?: throw IllegalStateException("Could not create \"$fileName\" in selected folder.")
        val actualLeaf = queryDisplayName(createdUri) ?: leafName
        return Pair(createdUri, buildRelativeName(directories, actualLeaf))
    }

    private fun parseContentUri(rawUri: String): Uri {
        val uri = Uri.parse(rawUri)
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) {
            throw SecurityException("Only content:// URIs are permitted for SAF storage.")
        }
        return uri
    }

    private fun writeTextFileToTree(
        treeUriStr: String,
        fileName: String,
        content: String,
        mimeType: String,
    ): String {
        val treeUri = parseContentUri(treeUriStr)
        val (docUri, _) = getOrCreateChildDocument(treeUri, fileName, mimeType)
        val output = contentResolver.openOutputStream(docUri, "wt")
            ?: contentResolver.openOutputStream(docUri, "w")
            ?: throw IllegalStateException("Could not open \"$fileName\" for writing.")
        output.use { stream ->
            stream.write(content.toByteArray(StandardCharsets.UTF_8))
            stream.flush()
        }
        return docUri.toString()
    }

    private fun readTextFileFromTree(treeUriStr: String, fileName: String): String? {
        val treeUri = parseContentUri(treeUriStr)
        val docUri = findChildDocumentUri(treeUri, fileName) ?: return null
        val input = contentResolver.openInputStream(docUri)
            ?: throw IllegalStateException("Could not open \"$fileName\" for reading.")
        return input.use { stream ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var totalRead = 0
            while (true) {
                val read = stream.read(buffer)
                if (read <= 0) break
                totalRead += read
                if (totalRead > SecurityValidationHelpers.MAX_TEXT_READ_BYTES) {
                    throw IllegalStateException("File exceeds 64 MB text read limit.")
                }
                out.write(buffer, 0, read)
            }
            out.toString(StandardCharsets.UTF_8.name())
        }
    }

    private fun copyLocalFileToTree(
        treeUriStr: String,
        sourcePath: String,
        fileName: String,
        mimeType: String,
    ): Map<String, String> {
        val rawSource = File(sourcePath)
        if (!SecurityValidationHelpers.isRegularNonSymlinkFile(rawSource) ||
            SecurityValidationHelpers.isBlockedSensitiveFile(rawSource)
        ) {
            throw SecurityException("Blocked unsafe or non-existent source file.")
        }
        val source = rawSource.canonicalFile
        val treeUri = parseContentUri(treeUriStr)
        val (docUri, actualRelativeName) = getOrCreateChildDocument(treeUri, fileName, mimeType)
        val output = contentResolver.openOutputStream(docUri, "wt")
            ?: contentResolver.openOutputStream(docUri, "w")
            ?: throw IllegalStateException("Could not write \"$fileName\" to selected folder.")
        FileInputStream(source).use { input ->
            output.use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    out.write(buffer, 0, read)
                }
                out.flush()
            }
        }
        return mapOf(
            "uri" to docUri.toString(),
            "name" to actualRelativeName,
        )
    }

    private fun listFilesInTree(treeUriStr: String): List<Map<String, String>> {
        val treeUri = parseContentUri(treeUriStr)
        val treeDocId = DocumentsContract.getTreeDocumentId(treeUri)
        val results = mutableListOf<Map<String, String>>()
        val visited = mutableSetOf<String>()
        collectFilesInTree(treeUri, treeDocId, "", results, visited, depth = 0)
        return results
    }

    private fun collectFilesInTree(
        treeUri: Uri,
        parentDocId: String,
        prefix: String,
        results: MutableList<Map<String, String>>,
        visitedDocIds: MutableSet<String>,
        depth: Int,
    ) {
        if (depth > SecurityValidationHelpers.MAX_SAF_TREE_DEPTH) return
        if (results.size >= SecurityValidationHelpers.MAX_SAF_TREE_ENTRIES) return
        if (!visitedDocIds.add(parentDocId)) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                if (results.size >= SecurityValidationHelpers.MAX_SAF_TREE_ENTRIES) break
                val docId = if (idIdx >= 0) cursor.getString(idIdx) else continue
                val name = if (nameIdx >= 0) cursor.getString(nameIdx) else continue
                if (docId.isNullOrBlank() || name.isNullOrBlank()) continue
                val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
                val relativeName = if (prefix.isEmpty()) name else "$prefix/$name"
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    collectFilesInTree(
                        treeUri,
                        docId,
                        relativeName,
                        results,
                        visitedDocIds,
                        depth = depth + 1,
                    )
                } else {
                    val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                    results.add(
                        mapOf(
                            "uri" to docUri.toString(),
                            "name" to relativeName,
                        ),
                    )
                }
            }
        }
    }

    private fun renameTreeDocument(
        treeUriStr: String?,
        documentUriStr: String,
        currentName: String?,
        newFileName: String,
    ): Map<String, String> {
        val docUri = parseContentUri(documentUriStr)
        val (targetDirs, targetLeaf) = parseRelativePathSegments(newFileName)
        val currentDirs = if (!currentName.isNullOrBlank()) {
            try {
                parseRelativePathSegments(currentName).first
            } catch (_: Throwable) {
                null
            }
        } else {
            null
        }

        val staysInSameFolder = treeUriStr.isNullOrBlank() ||
            (currentDirs != null && currentDirs == targetDirs) ||
            (currentDirs == null && targetDirs.isEmpty())

        if (staysInSameFolder) {
            val renamedUri = DocumentsContract.renameDocument(
                contentResolver,
                docUri,
                targetLeaf,
            ) ?: throw IllegalStateException("Could not rename document to \"$newFileName\".")
            val actualLeaf = queryDisplayName(renamedUri) ?: targetLeaf
            return mapOf(
                "uri" to renamedUri.toString(),
                "name" to buildRelativeName(targetDirs, actualLeaf),
            )
        }

        val nonNullTreeUriStr = treeUriStr
            ?: throw IllegalStateException("Missing folder URI for cross-folder move.")
        val treeUri = parseContentUri(nonNullTreeUriStr)
        val mimeType = try {
            contentResolver.getType(docUri)
        } catch (_: Throwable) {
            null
        } ?: "application/octet-stream"
        val (targetUri, actualRelativeName) = getOrCreateChildDocument(
            treeUri = treeUri,
            fileName = buildRelativeName(targetDirs, targetLeaf),
            mimeType = mimeType,
        )
        if (targetUri != docUri) {
            val input = contentResolver.openInputStream(docUri)
                ?: throw IllegalStateException("Could not read source document for move.")
            val output = contentResolver.openOutputStream(targetUri, "wt")
                ?: contentResolver.openOutputStream(targetUri, "w")
                ?: throw IllegalStateException("Could not write target document \"$newFileName\".")
            input.use { src ->
                output.use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = src.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
            try {
                DocumentsContract.deleteDocument(contentResolver, docUri)
            } catch (_: Throwable) {
                // Target file is already written; ignore cleanup failure on source.
            }
        }
        return mapOf(
            "uri" to targetUri.toString(),
            "name" to actualRelativeName,
        )
    }

    private fun queryDisplayName(docUri: Uri): String? {
        return try {
            val projection = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            contentResolver.query(docUri, projection, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun registerNetworkObserver() {
        unregisterNetworkObserver()
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                notifyNetworkChanged()
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                notifyNetworkChanged()
            }

            override fun onLost(network: Network) {
                notifyNetworkChanged()
            }
        }
        try {
            lastNotifiedNetworkType = currentNetworkType()
            cm.registerDefaultNetworkCallback(callback)
            networkCallback = callback
        } catch (_: Throwable) {
            // Fall back to on-demand getNetworkType queries if registration fails.
        }
    }

    private fun unregisterNetworkObserver() {
        val callback = networkCallback ?: return
        networkCallback = null
        lastNotifiedNetworkType = null
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return
        try {
            cm.unregisterNetworkCallback(callback)
        } catch (_: Throwable) {
            // Ignore if already unregistered.
        }
    }

    private fun notifyNetworkChanged() {
        val type = currentNetworkType()
        if (type == lastNotifiedNetworkType) return
        lastNotifiedNetworkType = type
        runOnUiThread {
            val channel = networkStatusChannel ?: return@runOnUiThread
            channel.invokeMethod("networkChanged", type)
        }
    }

    private fun currentNetworkType(): String {
        val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return "wifi"
        val activeNetwork = cm.activeNetwork ?: return "none"
        val caps = cm.getNetworkCapabilities(activeNetwork) ?: return "none"
        if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
            return "none"
        }
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        ) {
            return "wifi"
        }
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) {
            return "mobile"
        }
        return "wifi"
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            FollowedTagsNotificationHelper.hasNotificationPermission(this)
        ) {
            result.success(true)
            return
        }
        val shouldRequest = pendingNotificationPermissionResults.isEmpty()
        pendingNotificationPermissionResults.add(result)
        if (shouldRequest) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST_CODE,
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pending = pendingNotificationPermissionResults.toList()
            pendingNotificationPermissionResults.clear()
            for (pendingResult in pending) {
                pendingResult.success(granted)
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun extractOpenSection(intent: Intent?): String? {
        return SecurityValidationHelpers.filterOpenSection(
            intent?.getStringExtra(FollowedTagsNotificationHelper.EXTRA_OPEN_SECTION),
        )
    }

    private fun launchShareText(text: String, subject: String?): Boolean {
        return try {
            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, text)
                if (!subject.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                }
            }
            startActivity(Intent.createChooser(sendIntent, null))
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun isAllowedShareContentUri(uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        val authority = uri.authority ?: return false
        if (authority == "$packageName.fileprovider") return false
        if (DocumentsContract.isDocumentUri(this, uri)) return true
        return authority == "media" ||
            authority == "com.android.externalstorage.documents" ||
            authority == "com.android.providers.downloads.documents" ||
            authority == "com.android.providers.media.documents"
    }

    private fun stageFileForShare(sourceFile: File): File? {
        if (!SecurityValidationHelpers.isRegularNonSymlinkFile(sourceFile)) return null
        if (SecurityValidationHelpers.isBlockedSensitiveFile(sourceFile)) return null

        val canonicalSource = sourceFile.canonicalFile
        val sharedMediaDir = File(cacheDir, "shared_media").apply { mkdirs() }
        val cutoff = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
        sharedMediaDir.listFiles()?.forEach { old ->
            if (old.isFile && old.lastModified() < cutoff) {
                old.delete()
            }
        }

        val canonicalSharedDir = sharedMediaDir.canonicalFile
        if (canonicalSource.parentFile == canonicalSharedDir) {
            return canonicalSource
        }

        val safeLeaf = SecurityValidationHelpers.sanitizeFileNameSegment(canonicalSource.name)
            .ifEmpty { "share_item" }
        val stagedFile = File(
            canonicalSharedDir,
            "${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}_$safeLeaf",
        )
        if (stagedFile.canonicalFile.parentFile != canonicalSharedDir) {
            return null
        }
        return try {
            FileInputStream(canonicalSource).use { input ->
                FileOutputStream(stagedFile).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
            stagedFile
        } catch (_: Throwable) {
            stagedFile.delete()
            null
        }
    }

    private fun launchShareFileAsync(
        filePath: String?,
        mimeType: String?,
        subject: String?,
        text: String?,
        result: MethodChannel.Result,
    ) {
        val cleanPath = filePath?.trim()
        try {
            storageExecutor.execute {
                val contentUri: Uri? = if (!cleanPath.isNullOrEmpty()) {
                    if (cleanPath.startsWith("content://")) {
                        try {
                            val parsed = Uri.parse(cleanPath)
                            if (isAllowedShareContentUri(parsed)) parsed else null
                        } catch (_: Throwable) {
                            null
                        }
                    } else {
                        val staged = stageFileForShare(File(cleanPath))
                        if (staged != null) {
                            try {
                                FileProvider.getUriForFile(
                                    applicationContext,
                                    "$packageName.fileprovider",
                                    staged,
                                )
                            } catch (_: Throwable) {
                                null
                            }
                        } else {
                            null
                        }
                    }
                } else {
                    null
                }

                val resolvedMime = if (contentUri != null) {
                    mimeType?.takeIf { it.isNotBlank() }
                        ?: try {
                            contentResolver.getType(contentUri)
                        } catch (_: Throwable) {
                            null
                        }
                        ?: "*/*"
                } else {
                    "*/*"
                }

                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        result.success(false)
                        return@runOnUiThread
                    }
                    result.success(
                        presentShareChooser(
                            contentUri = contentUri,
                            resolvedMime = resolvedMime,
                            subject = subject,
                            text = text,
                        ),
                    )
                }
            }
        } catch (_: RejectedExecutionException) {
            result.success(false)
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    private fun presentShareChooser(
        contentUri: Uri?,
        resolvedMime: String,
        subject: String?,
        text: String?,
    ): Boolean {
        if (contentUri != null) {
            try {
                val sendIntent = Intent(Intent.ACTION_SEND).apply {
                    type = resolvedMime
                    putExtra(Intent.EXTRA_STREAM, contentUri)
                    clipData = ClipData.newRawUri(null, contentUri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    if (!subject.isNullOrBlank()) {
                        putExtra(Intent.EXTRA_SUBJECT, subject)
                    }
                    if (!text.isNullOrBlank()) {
                        putExtra(Intent.EXTRA_TEXT, text)
                    }
                }
                val chooser = Intent.createChooser(sendIntent, null).apply {
                    clipData = ClipData.newRawUri(null, contentUri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                startActivity(chooser)
                return true
            } catch (_: Throwable) {
                // Fall through to text fallback below.
            }
        }

        if (!text.isNullOrBlank()) {
            return launchShareText(text = text, subject = subject)
        }
        return false
    }

    private fun handleShareInIntent(intent: Intent?, fromNewIntent: Boolean) {
        if (intent == null) return
        if (!fromNewIntent && (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return
        }
        val imageUri = extractSharedImageUri(intent) ?: return
        try {
            storageExecutor.execute {
                val cachedPath = try {
                    copySharedImageToCache(imageUri)
                } catch (_: Throwable) {
                    null
                } ?: return@execute
                runOnUiThread {
                    val channel = shareInChannel
                    if (channel != null && (fromNewIntent || shareInConsumedInitial)) {
                        channel.invokeMethod("onSharedImage", cachedPath)
                    } else {
                        pendingSharedImagePath = cachedPath
                    }
                }
            }
        } catch (_: Throwable) {
            // Ignore if executor is shutting down during activity teardown.
        }
    }

    private fun extractSharedImageUri(intent: Intent?): Uri? {
        if (intent?.action != Intent.ACTION_SEND) return null
        val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        } ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
        if (streamUri == null) return null

        val scheme = streamUri.scheme?.lowercase()
        if (scheme != ContentResolver.SCHEME_CONTENT &&
            scheme != ContentResolver.SCHEME_ANDROID_RESOURCE
        ) {
            return null
        }

        val resolvedType = try {
            contentResolver.getType(streamUri)
        } catch (_: Throwable) {
            null
        }
        if (resolvedType != null) {
            return if (resolvedType.startsWith("image/")) streamUri else null
        }

        val declaredType = intent.type
        return if (declaredType != null && declaredType.startsWith("image/")) {
            streamUri
        } else {
            null
        }
    }

    private fun copySharedImageToCache(uri: Uri): String {
        val sharedInDir = File(cacheDir, "shared_in").apply { mkdirs() }
        val cutoff = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
        val existingFiles = sharedInDir.listFiles()?.filter { it.isFile }?.toMutableList() ?: mutableListOf()
        val iterator = existingFiles.iterator()
        while (iterator.hasNext()) {
            val old = iterator.next()
            if (old.lastModified() < cutoff) {
                old.delete()
                iterator.remove()
            }
        }
        if (existingFiles.size >= 20) {
            existingFiles.sortBy { it.lastModified() }
            val toRemove = existingFiles.size - 19
            for (i in 0 until toRemove) {
                existingFiles[i].delete()
            }
        }

        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        val size = cursor.getLong(sizeIdx)
                        if (size > SecurityValidationHelpers.MAX_SHARED_IMAGE_BYTES) {
                            throw IllegalArgumentException("Shared image exceeds 50 MB limit.")
                        }
                    }
                }
            }
        } catch (e: IllegalArgumentException) {
            throw e
        } catch (_: Throwable) {
            // Some content providers do not support OpenableColumns.SIZE; enforce while streaming.
        }

        val target = File(
            sharedInDir,
            "shared_reverse_search_${System.currentTimeMillis()}_${UUID.randomUUID()}.img",
        )
        val input = contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Could not open shared image stream.")

        try {
            var writtenBytes = 0L
            val header = ByteArray(16)
            var headerBytes = 0
            input.use { src ->
                FileOutputStream(target).use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = src.read(buffer)
                        if (read <= 0) break
                        if (headerBytes < header.size) {
                            val toCopy = minOf(read, header.size - headerBytes)
                            System.arraycopy(buffer, 0, header, headerBytes, toCopy)
                            headerBytes += toCopy
                        }
                        writtenBytes += read
                        if (writtenBytes > SecurityValidationHelpers.MAX_SHARED_IMAGE_BYTES) {
                            throw IllegalArgumentException("Shared image exceeds 50 MB limit.")
                        }
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
            if (writtenBytes <= 0L) {
                throw IllegalArgumentException("Shared image stream was empty.")
            }
            if (!SecurityValidationHelpers.hasValidImageMagicBytes(header, headerBytes)) {
                throw IllegalArgumentException("Shared content is not a supported image format.")
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(target.absolutePath, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                throw IllegalArgumentException("Shared content could not be decoded as an image.")
            }
            return target.absolutePath
        } catch (t: Throwable) {
            target.delete()
            throw t
        }
    }

    companion object {
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 3051
        private const val PICK_DIRECTORY_REQUEST_CODE = 3052
        private const val PICK_MEDIA_FILE_REQUEST_CODE = 3053
        private const val PICK_MEDIA_FILES_REQUEST_CODE = 3054
        private const val NETWORK_STATUS_CHANNEL = "org.snuffyslime.e305/network_status"
        private const val STORAGE_CHANNEL = "org.snuffyslime.e305/storage"
        private const val APP_ICON_CHANNEL = "org.snuffyslime.e305/app_icon"
        private const val SHARE_CHANNEL = "org.snuffyslime.e305/share"
        private const val SHARE_IN_CHANNEL = "org.snuffyslime.e305/share_in"
        private val LAUNCHER_ALIASES = setOf(
            "org.snuffyslime.e305.LauncherClassic",
            "org.snuffyslime.e305.LauncherMidnight",
            "org.snuffyslime.e305.LauncherFoxfire",
            "org.snuffyslime.e305.LauncherForest",
            "org.snuffyslime.e305.LauncherSakura",
            "org.snuffyslime.e305.LauncherMonochrome",
        )
    }
}
