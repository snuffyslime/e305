package org.snuffyslime.e305

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class FollowedTagsSyncWorker(
    appContext: Context,
    workerParams: WorkerParameters,
) : Worker(appContext, workerParams) {

    private val cancelled = AtomicBoolean(false)
    private val activeLatch = AtomicReference<CountDownLatch?>(null)

    override fun onStopped() {
        cancelled.set(true)
        activeLatch.get()?.countDown()
        super.onStopped()
    }

    override fun doWork(): Result {
        FollowedTagsNotificationHelper.showProgress(
            context = applicationContext,
            message = "Checking followed tags…",
            completed = 0,
            total = 0,
        )

        cancelled.set(false)
        val latch = CountDownLatch(1)
        activeLatch.set(latch)
        val succeeded = AtomicBoolean(false)
        val mainHandler = Handler(Looper.getMainLooper())
        var engine: FlutterEngine? = null

        mainHandler.post {
            if (cancelled.get()) {
                latch.countDown()
                return@post
            }
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)

                if (cancelled.get()) {
                    latch.countDown()
                    return@post
                }

                val createdEngine = FlutterEngine(applicationContext)
                engine = createdEngine

                SecureStorageChannelHandler.register(
                    applicationContext,
                    createdEngine.dartExecutor.binaryMessenger,
                )

                MethodChannel(
                    createdEngine.dartExecutor.binaryMessenger,
                    WORKER_CHANNEL,
                ).setMethodCallHandler { call, result ->
                    when (call.method) {
                        "progress" -> {
                            if (!cancelled.get()) {
                                val completed = (call.argument<Number>("completed")?.toInt()) ?: 0
                                val total = (call.argument<Number>("total")?.toInt()) ?: 0
                                val message = call.argument<String>("message") ?: "Syncing followed tags…"
                                FollowedTagsNotificationHelper.showProgress(
                                    context = applicationContext,
                                    message = message,
                                    completed = completed,
                                    total = total,
                                )
                            }
                            result.success(null)
                        }

                        "complete" -> {
                            val ok = call.argument<Boolean>("success") ?: false
                            val newPostCount = (call.argument<Number>("newPostCount")?.toInt()) ?: 0
                            val rawArtistCounts = call.argument<Map<*, *>>("artistCounts")
                            val artistCounts = LinkedHashMap<String, Int>()
                            rawArtistCounts?.forEach { (k, v) ->
                                val key = k?.toString()
                                val count = (v as? Number)?.toInt()
                                if (!key.isNullOrBlank() && count != null && count > 0) {
                                    artistCounts[key] = count
                                }
                            }
                            if (!cancelled.get() && newPostCount > 0) {
                                FollowedTagsNotificationHelper.showNewPostsSummary(
                                    context = applicationContext,
                                    totalNewPosts = newPostCount,
                                    artistCounts = artistCounts,
                                )
                            } else {
                                FollowedTagsNotificationHelper.cancelProgress(applicationContext)
                            }
                            succeeded.set(ok)
                            result.success(null)
                            latch.countDown()
                        }

                        else -> result.notImplemented()
                    }
                }

                val entrypoint = DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:e305/data/followed_tags/followed_tags_sync_scheduler.dart",
                    "followedTagsBackgroundEntrypoint",
                )
                createdEngine.dartExecutor.executeDartEntrypoint(entrypoint)
            } catch (_: Throwable) {
                FollowedTagsNotificationHelper.cancelProgress(applicationContext)
                succeeded.set(false)
                latch.countDown()
            }
        }

        var completedInTime = false
        var wasInterrupted = false
        try {
            completedInTime = latch.await(4, TimeUnit.MINUTES)
        } catch (_: InterruptedException) {
            wasInterrupted = true
            completedInTime = false
        } finally {
            cancelled.set(true)
            activeLatch.set(null)
            val cleanupLatch = CountDownLatch(1)
            mainHandler.post {
                try {
                    engine?.destroy()
                } catch (_: Throwable) {
                    // Ignore engine teardown errors.
                } finally {
                    engine = null
                    FollowedTagsNotificationHelper.cancelProgress(applicationContext)
                    cleanupLatch.countDown()
                }
            }
            try {
                cleanupLatch.await(5, TimeUnit.SECONDS)
            } catch (_: InterruptedException) {
                wasInterrupted = true
            }
            FollowedTagsNotificationHelper.cancelProgress(applicationContext)
            if (wasInterrupted) {
                Thread.currentThread().interrupt()
            }
        }

        return if (completedInTime && succeeded.get()) {
            Result.success()
        } else {
            Result.retry()
        }
    }

    companion object {
        const val UNIQUE_WORK_NAME = "e305_followed_tags_sync"
        const val SCHEDULER_CHANNEL = "e305/followed_tags_scheduler"
        const val WORKER_CHANNEL = "e305/followed_tags_worker"

        fun schedulePeriodic(
            context: Context,
            intervalMinutes: Long,
            replaceExisting: Boolean,
        ) {
            val safeMinutes = intervalMinutes.coerceAtLeast(15L)
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()

            val request = PeriodicWorkRequestBuilder<FollowedTagsSyncWorker>(
                safeMinutes,
                TimeUnit.MINUTES,
            )
                .setConstraints(constraints)
                .build()

            val policy = if (replaceExisting) {
                ExistingPeriodicWorkPolicy.UPDATE
            } else {
                ExistingPeriodicWorkPolicy.KEEP
            }

            WorkManager.getInstance(context.applicationContext)
                .enqueueUniquePeriodicWork(UNIQUE_WORK_NAME, policy, request)
        }

        fun cancelPeriodic(context: Context) {
            WorkManager.getInstance(context.applicationContext)
                .cancelUniqueWork(UNIQUE_WORK_NAME)
            FollowedTagsNotificationHelper.cancelProgress(context.applicationContext)
        }
    }
}
