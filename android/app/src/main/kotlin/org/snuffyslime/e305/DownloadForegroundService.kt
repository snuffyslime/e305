package org.snuffyslime.e305

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.atomic.AtomicInteger

/**
 * Foreground service that keeps active HuggingFace AI model downloads and
 * single/batch post downloads alive when e305 is backgrounded, displaying
 * per-job progress notifications with Cancel actions and a completion summary.
 */
class DownloadForegroundService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null
    private var foregroundNotificationId: Int? = null
    private var isInForeground: Boolean = false
    private var lastStartId: Int = -1
    private var isStopping: Boolean = false

    override fun onCreate() {
        super.onCreate()
        ensureChannels(this)
        synchronized(stateLock) {
            isStopping = false
            activeService = this
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannels(this)
        synchronized(stateLock) {
            lastStartId = startId
            isStopping = false
            activeService = this
        }
        val action = intent?.action

        when (action) {
            ACTION_START_JOB -> {
                val jobId = intent.getStringExtra(EXTRA_JOB_ID)
                val job = synchronized(stateLock) {
                    if (jobId != null) {
                        activeJobs[jobId] ?: createJobFromIntent(intent)?.also {
                            activeJobs[jobId] = it
                        }
                    } else {
                        null
                    }
                }
                if (job != null) {
                    acquireOrRefreshWakeLock()
                    val notification = buildProgressNotification(this, job)
                    if (!isInForeground || foregroundNotificationId == job.notificationId) {
                        promoteToForeground(job.notificationId, notification)
                    } else {
                        postNotificationSafe(this, job.notificationId, notification)
                    }
                } else {
                    // startForegroundService() was called, so fulfill Android's
                    // startForeground() contract before stopping if the job
                    // already completed before onStartCommand ran.
                    val remaining = synchronized(stateLock) { activeJobs.values.firstOrNull() }
                    if (remaining != null) {
                        acquireOrRefreshWakeLock()
                        promoteToForeground(
                            remaining.notificationId,
                            buildProgressNotification(this, remaining),
                        )
                    } else {
                        val fallbackNotification = buildFallbackPlaceholderNotification(this)
                        promoteToForeground(FALLBACK_NOTIFICATION_ID, fallbackNotification)
                        stopForegroundAndSelf()
                    }
                }
            }

            ACTION_UPDATE_JOB -> {
                val jobId = intent.getStringExtra(EXTRA_JOB_ID)
                val job = synchronized(stateLock) {
                    if (jobId != null) activeJobs[jobId] else null
                }
                if (job != null) {
                    acquireOrRefreshWakeLock()
                    val notification = buildProgressNotification(this, job)
                    if (!isInForeground) {
                        promoteToForeground(job.notificationId, notification)
                    } else {
                        postNotificationSafe(this, job.notificationId, notification)
                    }
                }
            }

            ACTION_CANCEL_FROM_NOTIFICATION -> {
                val jobId = intent.getStringExtra(EXTRA_JOB_ID)
                if (!jobId.isNullOrBlank()) {
                    handleCancelFromNotification(jobId)
                }
            }

            ACTION_SYNC_STATE -> {
                syncForegroundWithActiveJobs()
            }

            else -> {
                syncForegroundWithActiveJobs()
            }
        }

        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int) {
        handleServiceTimeout()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        handleServiceTimeout()
    }

    private fun handleServiceTimeout() {
        val timedOutIds = synchronized(stateLock) {
            val ids = activeJobs.keys.toList()
            for (job in activeJobs.values) {
                NotificationManagerCompat.from(this).cancel(job.notificationId)
            }
            activeJobs.clear()
            ids
        }
        stopForegroundAndSelf(forceStop = true)
        if (timedOutIds.isNotEmpty()) {
            timeoutCallback?.invoke(timedOutIds)
        }
    }

    override fun onDestroy() {
        synchronized(stateLock) {
            isStopping = true
            if (activeService === this) {
                activeService = null
            }
        }
        releaseWakeLock()
        isInForeground = false
        foregroundNotificationId = null
        super.onDestroy()
    }

    private fun handleCancelFromNotification(jobId: String) {
        val removed = synchronized(stateLock) {
            activeJobs.remove(jobId)
        }
        if (removed != null) {
            cancelProgressNotification(removed)
        }
        syncForegroundWithActiveJobs()
        cancelCallback?.invoke(jobId)
    }

    internal fun onJobUpdatedDirect(job: ActiveJob) {
        mainHandler.post {
            val current = synchronized(stateLock) {
                if (isStopping) null else activeJobs[job.jobId]
            } ?: return@post
            acquireOrRefreshWakeLock()
            val notification = buildProgressNotification(this, current)
            if (!isInForeground) {
                promoteToForeground(current.notificationId, notification)
            } else {
                postNotificationSafe(this, current.notificationId, notification)
            }
        }
    }

    internal fun stopFromTeardown() {
        val stopAction = Runnable {
            stopForegroundAndSelf(forceStop = true)
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            stopAction.run()
        } else {
            mainHandler.post(stopAction)
        }
    }

    internal fun onJobRemovedDirect(
        removed: ActiveJob?,
        showResult: Boolean,
        resultTitle: String?,
        resultSubtitle: String?,
        success: Boolean,
        jobId: String,
    ) {
        mainHandler.post {
            if (removed != null) {
                cancelProgressNotification(removed)
            }
            syncForegroundWithActiveJobs()
            if (showResult && !resultTitle.isNullOrBlank()) {
                showResultNotification(
                    context = this,
                    jobId = jobId,
                    title = resultTitle,
                    subtitle = resultSubtitle.orEmpty(),
                    success = success,
                )
            }
        }
    }

    private fun cancelProgressNotification(removed: ActiveJob) {
        val nextJob = synchronized(stateLock) { activeJobs.values.firstOrNull() }
        if (isInForeground && foregroundNotificationId == removed.notificationId) {
            if (nextJob != null) {
                promoteToForeground(
                    nextJob.notificationId,
                    buildProgressNotification(this, nextJob),
                )
                NotificationManagerCompat.from(this).cancel(removed.notificationId)
            } else {
                // Will be removed by stopForegroundAndSelf().
            }
        } else {
            NotificationManagerCompat.from(this).cancel(removed.notificationId)
        }
    }

    private fun syncForegroundWithActiveJobs() {
        val nextJob = synchronized(stateLock) { activeJobs.values.firstOrNull() }
        if (nextJob == null) {
            stopForegroundAndSelf()
        } else if (!isInForeground ||
            synchronized(stateLock) {
                activeJobs.values.none { it.notificationId == foregroundNotificationId }
            }
        ) {
            acquireOrRefreshWakeLock()
            promoteToForeground(
                nextJob.notificationId,
                buildProgressNotification(this, nextJob),
            )
        }
    }

    private fun promoteToForeground(notificationId: Int, notification: Notification) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceCompat.startForeground(
                    this,
                    notificationId,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else {
                startForeground(notificationId, notification)
            }
            isInForeground = true
            foregroundNotificationId = notificationId
        } catch (_: Throwable) {
            // If Android blocks foreground promotion (e.g., restricted background start),
            // release the WakeLock so it isn't held without foreground status, and still
            // surface the progress notification when permitted.
            releaseWakeLock()
            isInForeground = false
            foregroundNotificationId = null
            postNotificationSafe(this, notificationId, notification)
        }
    }

    private fun stopForegroundAndSelf(forceStop: Boolean = false) {
        val stopId = synchronized(stateLock) {
            if (!forceStop && activeJobs.isNotEmpty()) {
                return
            }
            isStopping = true
            if (activeService === this) {
                activeService = null
            }
            lastStartId
        }
        releaseWakeLock()
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Throwable) {
            // Ignore if not currently in foreground.
        }
        isInForeground = false
        foregroundNotificationId = null
        val stopped = if (!forceStop && stopId != -1) {
            stopSelfResult(stopId)
        } else {
            stopSelf()
            true
        }
        if (!stopped) {
            // A newer onStartCommand arrived before stopSelfResult ran; keep this instance live.
            synchronized(stateLock) {
                isStopping = false
                if (activeService == null) {
                    activeService = this
                }
            }
        }
    }

    private fun acquireOrRefreshWakeLock() {
        try {
            val lock = wakeLock ?: run {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKELOCK_TAG).apply {
                    setReferenceCounted(false)
                    wakeLock = this
                }
            }
            lock.acquire(WAKELOCK_TIMEOUT_MS)
        } catch (_: Throwable) {
            // WakeLock is best-effort; download still runs without it.
        }
    }

    private fun releaseWakeLock() {
        try {
            val lock = wakeLock
            if (lock != null && lock.isHeld) {
                lock.release()
            }
        } catch (_: Throwable) {
            // Ignore already-released WakeLock.
        }
        wakeLock = null
    }

    internal data class ActiveJob(
        val jobId: String,
        val kind: String,
        val title: String,
        val subtitle: String,
        val progress: Int,
        val indeterminate: Boolean,
        val notificationId: Int,
    )

    companion object {
        const val CHANNEL_NAME = "org.snuffyslime.e305/background_downloads"
        const val CHANNEL_PROGRESS = "e305_downloads_progress"
        const val CHANNEL_RESULTS = "e305_downloads_results"

        private const val ACTION_START_JOB = "org.snuffyslime.e305.action.START_DOWNLOAD_JOB"
        private const val ACTION_UPDATE_JOB = "org.snuffyslime.e305.action.UPDATE_DOWNLOAD_JOB"
        private const val ACTION_SYNC_STATE = "org.snuffyslime.e305.action.SYNC_DOWNLOAD_STATE"
        private const val ACTION_CANCEL_FROM_NOTIFICATION =
            "org.snuffyslime.e305.action.CANCEL_DOWNLOAD_JOB"

        private const val EXTRA_JOB_ID = "job_id"
        private const val EXTRA_KIND = "kind"
        private const val EXTRA_TITLE = "title"
        private const val EXTRA_SUBTITLE = "subtitle"
        private const val EXTRA_PROGRESS = "progress"
        private const val EXTRA_INDETERMINATE = "indeterminate"

        private const val WAKELOCK_TAG = "e305:BackgroundDownloadWakeLock"
        private const val WAKELOCK_TIMEOUT_MS = 30L * 60L * 1000L

        private const val FALLBACK_NOTIFICATION_ID = 3099
        private const val PROGRESS_NOTIFICATION_BASE = 3100
        private const val RESULT_NOTIFICATION_BASE = 4100
        private const val NOTIFICATION_ID_SPAN = 1000

        private val stateLock = Any()
        private val activeJobs = LinkedHashMap<String, ActiveJob>()
        private val nextProgressSeq = AtomicInteger(0)
        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var activeService: DownloadForegroundService? = null

        @Volatile
        private var cancelCallback: ((String) -> Unit)? = null

        @Volatile
        private var timeoutCallback: ((List<String>) -> Unit)? = null

        fun setCancelCallback(callback: ((String) -> Unit)?) {
            cancelCallback = callback
        }

        fun setTimeoutCallback(callback: ((List<String>) -> Unit)?) {
            timeoutCallback = callback
        }

        fun hasActiveJobs(): Boolean = synchronized(stateLock) { activeJobs.isNotEmpty() }

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE)
                as? NotificationManager ?: return

            val progressChannel = NotificationChannel(
                CHANNEL_PROGRESS,
                "Download progress",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shows ongoing progress for AI model and post downloads"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }

            val resultsChannel = NotificationChannel(
                CHANNEL_RESULTS,
                "Download results",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Notifies when AI model or post downloads finish or fail"
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            }

            manager.createNotificationChannel(progressChannel)
            manager.createNotificationChannel(resultsChannel)
        }

        fun startJob(
            context: Context,
            jobId: String,
            kind: String,
            title: String,
            subtitle: String,
            progress: Int,
            indeterminate: Boolean,
        ) {
            ensureChannels(context)
            val (job, service) = synchronized(stateLock) {
                val existing = activeJobs[jobId]
                val notifId = existing?.notificationId ?: allocateProgressNotificationId()
                val created = ActiveJob(
                    jobId = jobId,
                    kind = kind,
                    title = title,
                    subtitle = subtitle,
                    progress = progress.coerceIn(0, 100),
                    indeterminate = indeterminate,
                    notificationId = notifId,
                ).also { activeJobs[jobId] = it }
                val running = activeService?.takeUnless { it.isStopping }
                created to running
            }

            if (service != null) {
                service.onJobUpdatedDirect(job)
                return
            }

            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_START_JOB
                putExtra(EXTRA_JOB_ID, job.jobId)
                putExtra(EXTRA_KIND, job.kind)
                putExtra(EXTRA_TITLE, job.title)
                putExtra(EXTRA_SUBTITLE, job.subtitle)
                putExtra(EXTRA_PROGRESS, job.progress)
                putExtra(EXTRA_INDETERMINATE, job.indeterminate)
            }
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: Throwable) {
                try {
                    context.startService(intent)
                } catch (_: Throwable) {
                    postNotificationSafe(
                        context,
                        job.notificationId,
                        buildProgressNotification(context, job),
                    )
                }
            }
        }

        fun updateJob(
            context: Context,
            jobId: String,
            kind: String,
            title: String,
            subtitle: String,
            progress: Int,
            indeterminate: Boolean,
        ) {
            ensureChannels(context)
            val (job, service) = synchronized(stateLock) {
                val existing = activeJobs[jobId]
                val notifId = existing?.notificationId ?: allocateProgressNotificationId()
                val created = ActiveJob(
                    jobId = jobId,
                    kind = kind,
                    title = title,
                    subtitle = subtitle,
                    progress = progress.coerceIn(0, 100),
                    indeterminate = indeterminate,
                    notificationId = notifId,
                ).also { activeJobs[jobId] = it }
                val running = activeService?.takeUnless { it.isStopping }
                created to running
            }

            if (service != null) {
                service.onJobUpdatedDirect(job)
                return
            }

            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_UPDATE_JOB
                putExtra(EXTRA_JOB_ID, job.jobId)
            }
            try {
                context.startService(intent)
            } catch (_: Throwable) {
                postNotificationSafe(
                    context,
                    job.notificationId,
                    buildProgressNotification(context, job),
                )
            }
        }

        fun finishJob(
            context: Context,
            jobId: String,
            title: String,
            subtitle: String,
            success: Boolean,
            showResult: Boolean,
        ) {
            ensureChannels(context)
            val (removed, service) = synchronized(stateLock) {
                val item = activeJobs.remove(jobId)
                val running = activeService?.takeUnless { it.isStopping }
                item to running
            }
            if (service != null) {
                service.onJobRemovedDirect(
                    removed = removed,
                    showResult = showResult,
                    resultTitle = title,
                    resultSubtitle = subtitle,
                    success = success,
                    jobId = jobId,
                )
                return
            }

            if (removed != null) {
                NotificationManagerCompat.from(context).cancel(removed.notificationId)
            }
            if (showResult && title.isNotBlank()) {
                showResultNotification(
                    context = context,
                    jobId = jobId,
                    title = title,
                    subtitle = subtitle,
                    success = success,
                )
            }
        }

        fun cancelJob(context: Context, jobId: String) {
            val (removed, service) = synchronized(stateLock) {
                val item = activeJobs.remove(jobId)
                val running = activeService?.takeUnless { it.isStopping }
                item to running
            }
            if (service != null) {
                service.onJobRemovedDirect(
                    removed = removed,
                    showResult = false,
                    resultTitle = null,
                    resultSubtitle = null,
                    success = false,
                    jobId = jobId,
                )
                return
            }
            if (removed != null) {
                NotificationManagerCompat.from(context).cancel(removed.notificationId)
            }
        }

        fun cancelAllAndStop(context: Context) {
            val (removedJobs, service) = synchronized(stateLock) {
                val jobs = activeJobs.values.toList()
                activeJobs.clear()
                jobs to activeService
            }
            val appContext = context.applicationContext
            val nm = NotificationManagerCompat.from(appContext)
            for (job in removedJobs) {
                try {
                    nm.cancel(job.notificationId)
                } catch (_: Throwable) {
                    // Ignore notification cleanup errors.
                }
            }
            if (service != null) {
                service.stopFromTeardown()
            } else {
                try {
                    appContext.stopService(
                        Intent(appContext, DownloadForegroundService::class.java),
                    )
                } catch (_: Throwable) {
                    // Ignore if service is not running.
                }
            }
        }

        private fun allocateProgressNotificationId(): Int {
            val usedIds = activeJobs.values.mapTo(HashSet()) { it.notificationId }
            for (attempt in 0 until NOTIFICATION_ID_SPAN) {
                val offset = (nextProgressSeq.getAndIncrement() and 0x7FFFFFFF) % NOTIFICATION_ID_SPAN
                val candidate = PROGRESS_NOTIFICATION_BASE + offset
                if (candidate !in usedIds) {
                    return candidate
                }
            }
            return PROGRESS_NOTIFICATION_BASE +
                ((nextProgressSeq.getAndIncrement() and 0x7FFFFFFF) % NOTIFICATION_ID_SPAN)
        }

        private fun resultNotificationIdFor(jobId: String): Int {
            return RESULT_NOTIFICATION_BASE + ((jobId.hashCode() and 0x7FFFFFFF) % NOTIFICATION_ID_SPAN)
        }

        private fun createJobFromIntent(intent: Intent): ActiveJob? {
            val jobId = intent.getStringExtra(EXTRA_JOB_ID)?.takeIf { it.isNotBlank() }
                ?: return null
            return ActiveJob(
                jobId = jobId,
                kind = intent.getStringExtra(EXTRA_KIND) ?: "post",
                title = intent.getStringExtra(EXTRA_TITLE) ?: "Downloading…",
                subtitle = intent.getStringExtra(EXTRA_SUBTITLE) ?: "",
                progress = intent.getIntExtra(EXTRA_PROGRESS, 0).coerceIn(0, 100),
                indeterminate = intent.getBooleanExtra(EXTRA_INDETERMINATE, true),
                notificationId = allocateProgressNotificationId(),
            )
        }

        private fun buildProgressNotification(context: Context, job: ActiveJob): Notification {
            val cancelIntent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_CANCEL_FROM_NOTIFICATION
                putExtra(EXTRA_JOB_ID, job.jobId)
            }
            val cancelPendingIntent = PendingIntent.getService(
                context,
                job.notificationId,
                cancelIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val publicVersion = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle("e305")
                .setContentText("Downloading in background")
                .build()

            val builder = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle(job.title.ifBlank { "Downloading…" })
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .setProgress(
                    if (job.indeterminate) 0 else 100,
                    if (job.indeterminate) 0 else job.progress.coerceIn(0, 100),
                    job.indeterminate,
                )
                .setContentIntent(buildOpenAppIntent(context, job.notificationId))
                .addAction(0, "Cancel", cancelPendingIntent)

            if (job.subtitle.isNotBlank()) {
                builder.setContentText(job.subtitle)
                if (job.subtitle.length > 40) {
                    builder.setStyle(NotificationCompat.BigTextStyle().bigText(job.subtitle))
                }
            }
            return builder.build()
        }

        private fun buildFallbackPlaceholderNotification(context: Context): Notification {
            val publicVersion = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle("e305")
                .setContentText("Finishing download…")
                .build()
            return NotificationCompat.Builder(context, CHANNEL_PROGRESS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle("Finishing download…")
                .setOngoing(false)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .build()
        }

        private fun showResultNotification(
            context: Context,
            jobId: String,
            title: String,
            subtitle: String,
            success: Boolean,
        ) {
            if (!FollowedTagsNotificationHelper.hasNotificationPermission(context)) return
            ensureChannels(context)

            val publicVersion = NotificationCompat.Builder(context, CHANNEL_RESULTS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle("e305")
                .setContentText(if (success) "Download complete" else "Download failed")
                .build()

            val resultNotifId = resultNotificationIdFor(jobId)
            val builder = NotificationCompat.Builder(context, CHANNEL_RESULTS)
                .setSmallIcon(R.drawable.ic_stat_e305_slime)
                .setContentTitle(title)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .setCategory(
                    if (success) {
                        NotificationCompat.CATEGORY_STATUS
                    } else {
                        NotificationCompat.CATEGORY_ERROR
                    },
                )
                .setContentIntent(buildOpenAppIntent(context, resultNotifId))

            if (subtitle.isNotBlank()) {
                builder.setContentText(subtitle)
                if (subtitle.length > 40) {
                    builder.setStyle(NotificationCompat.BigTextStyle().bigText(subtitle))
                }
            }

            postNotificationSafe(context, resultNotifId, builder.build())
        }

        private fun buildOpenAppIntent(context: Context, requestCode: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            return PendingIntent.getActivity(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun postNotificationSafe(
            context: Context,
            notificationId: Int,
            notification: Notification,
        ) {
            if (!FollowedTagsNotificationHelper.hasNotificationPermission(context)) return
            try {
                NotificationManagerCompat.from(context).notify(notificationId, notification)
            } catch (_: SecurityException) {
                // Permission may have been revoked between check and notify.
            }
        }
    }
}
