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

class TagSyncWorker(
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
                    if (call.method == "complete") {
                        val ok = call.argument<Boolean>("success") ?: false
                        succeeded.set(ok)
                        result.success(null)
                        latch.countDown()
                    } else {
                        result.notImplemented()
                    }
                }

                val entrypoint = DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:e305/data/tags/tag_sync_scheduler.dart",
                    "tagSyncBackgroundEntrypoint",
                )
                createdEngine.dartExecutor.executeDartEntrypoint(entrypoint)
            } catch (_: Throwable) {
                succeeded.set(false)
                latch.countDown()
            }
        }

        var completedInTime = false
        var wasInterrupted = false
        try {
            // Stay within WorkManager's 10-minute cap while exceeding Dart's 5-minute file timeout.
            completedInTime = latch.await(9, TimeUnit.MINUTES)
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
                    cleanupLatch.countDown()
                }
            }
            try {
                cleanupLatch.await(5, TimeUnit.SECONDS)
            } catch (_: InterruptedException) {
                wasInterrupted = true
            }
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
        const val UNIQUE_WORK_NAME = "e305_nightly_tag_db_sync"
        const val SCHEDULER_CHANNEL = "e305/tag_sync_scheduler"
        const val WORKER_CHANNEL = "e305/tag_sync_worker"

        fun scheduleNightly(
            context: Context,
            wifiOnly: Boolean,
            initialDelayMinutes: Long,
            replaceExisting: Boolean,
        ) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(
                    if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED,
                )
                .setRequiresBatteryNotLow(true)
                .build()

            val request = PeriodicWorkRequestBuilder<TagSyncWorker>(24, TimeUnit.HOURS)
                .setInitialDelay(initialDelayMinutes.coerceAtLeast(1L), TimeUnit.MINUTES)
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
    }
}
