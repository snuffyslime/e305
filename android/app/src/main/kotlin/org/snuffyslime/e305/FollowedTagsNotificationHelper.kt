package org.snuffyslime.e305

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

object FollowedTagsNotificationHelper {
    const val CHANNEL_PROGRESS = "e305_followed_tags_progress"
    const val CHANNEL_UPDATES = "e305_followed_tags_updates"
    const val EXTRA_OPEN_SECTION = "e305_open_section"
    const val SECTION_FOLLOWED_TAGS = "followed_tags"

    private const val PROGRESS_NOTIFICATION_ID = 2001
    private const val SUMMARY_NOTIFICATION_ID = 2002

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return

        val progressChannel = NotificationChannel(
            CHANNEL_PROGRESS,
            "Followed tags sync progress",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Shows progress while syncing followed tags in the background"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }

        val updatesChannel = NotificationChannel(
            CHANNEL_UPDATES,
            "Followed tags updates",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Notifies when followed artists or tags have new posts"
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
        }

        manager.createNotificationChannel(progressChannel)
        manager.createNotificationChannel(updatesChannel)
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun showProgress(
        context: Context,
        message: String,
        completed: Int,
        total: Int,
    ) {
        if (!hasNotificationPermission(context)) return
        ensureChannels(context)

        val publicVersion = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
            .setSmallIcon(R.drawable.ic_stat_e305_slime)
            .setContentTitle("e305")
            .setContentText("Syncing followed tags")
            .build()

        val indeterminate = total <= 0
        val builder = NotificationCompat.Builder(context, CHANNEL_PROGRESS)
            .setSmallIcon(R.drawable.ic_stat_e305_slime)
            .setContentTitle("Syncing followed tags")
            .setContentText(message.ifBlank { "Checking for new posts…" })
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setProgress(total.coerceAtLeast(0), completed.coerceAtLeast(0), indeterminate)
            .setContentIntent(buildOpenFollowedTagsIntent(context))

        try {
            NotificationManagerCompat.from(context).notify(
                PROGRESS_NOTIFICATION_ID,
                builder.build(),
            )
        } catch (_: SecurityException) {
            // Permission may have been revoked between check and notify.
        }
    }

    fun cancelProgress(context: Context) {
        NotificationManagerCompat.from(context).cancel(PROGRESS_NOTIFICATION_ID)
    }

    fun showNewPostsSummary(
        context: Context,
        totalNewPosts: Int,
        artistCounts: Map<String, Int>,
    ) {
        cancelProgress(context)
        if (totalNewPosts <= 0 || !hasNotificationPermission(context)) return
        ensureChannels(context)

        val sortedArtists = artistCounts.entries.sortedWith(
            compareByDescending<Map.Entry<String, Int>> { it.value }
                .thenBy { it.key },
        )

        val title = if (totalNewPosts == 1) {
            "1 new post from followed tags"
        } else {
            "$totalNewPosts new posts from followed tags"
        }

        val compactSummary = if (sortedArtists.isEmpty()) {
            "Tap to view your followed tags feed"
        } else {
            val preview = sortedArtists.take(4).joinToString(", ") { (artist, count) ->
                "$artist ($count)"
            }
            if (sortedArtists.size > 4) {
                "$preview +${sortedArtists.size - 4} more"
            } else {
                preview
            }
        }

        val inboxStyle = NotificationCompat.InboxStyle()
            .setBigContentTitle(title)
        for ((artist, count) in sortedArtists.take(6)) {
            val suffix = if (count == 1) "1 post" else "$count posts"
            inboxStyle.addLine("$artist — $suffix")
        }
        if (sortedArtists.size > 6) {
            inboxStyle.setSummaryText("+${sortedArtists.size - 6} more artists")
        }

        val publicVersion = NotificationCompat.Builder(context, CHANNEL_UPDATES)
            .setSmallIcon(R.drawable.ic_stat_e305_slime)
            .setContentTitle("e305")
            .setContentText(title)
            .setNumber(totalNewPosts)
            .build()

        val builder = NotificationCompat.Builder(context, CHANNEL_UPDATES)
            .setSmallIcon(R.drawable.ic_stat_e305_slime)
            .setContentTitle(title)
            .setContentText(compactSummary)
            .setStyle(inboxStyle)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setCategory(NotificationCompat.CATEGORY_SOCIAL)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setNumber(totalNewPosts)
            .setContentIntent(buildOpenFollowedTagsIntent(context))

        try {
            NotificationManagerCompat.from(context).notify(
                SUMMARY_NOTIFICATION_ID,
                builder.build(),
            )
        } catch (_: SecurityException) {
            // Permission may have been revoked between check and notify.
        }
    }

    private fun buildOpenFollowedTagsIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_OPEN_SECTION, SECTION_FOLLOWED_TAGS)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getActivity(context, 2002, intent, flags)
    }
}
