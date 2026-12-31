// WHAT: Benachrichtigungen zeigen und zurücknehmen (PLAN D5: ohne Inhalt – den Text liefert Dart).  Ein Tipp öffnet die App und meldet Dart, welche Aktion gemeint war.
// WHY: Texte kommen aus Dart, damit keine Benachrichtigung Inhalt oder Dateinamen zeigt (PLAN D5).
package com.martin27222.simpleshare

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

// WHY neue Kennung: Android ändert die Wichtigkeit eines bestehenden Kanals nicht mehr.
// Der alte Kanal "events" (mit Ton) wird gelöscht.
const val CHANNEL_EVENTS = "events_silent"
private const val CHANNEL_EVENTS_OLD = "events"
const val CHANNEL_SERVICE = "service"
private const val NOTICE_ID = 1

class Notices(private val context: Context) {
    private val manager get() = context.getSystemService(NotificationManager::class.java)

    init {
        ensureChannels(context)
    }

    fun show(key: String, title: String, text: String, action: String, itemId: String?) {
        val open = Intent(context, MainActivity::class.java)
            .setAction(ACTION_NOTICE)
            .putExtra(EXTRA_NOTICE_ACTION, action)
            .putExtra(EXTRA_NOTICE_ITEM, itemId)
        val tap = PendingIntent.getActivity(
            context,
            key.hashCode(),
            open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = Notification.Builder(context, CHANNEL_EVENTS)
            .setSmallIcon(R.drawable.ic_stat_share)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .build()
        manager.notify(key, NOTICE_ID, notification)
    }

    fun cancel(key: String) = manager.cancel(key, NOTICE_ID)

    companion object {
        fun ensureChannels(context: Context) {
            val manager = context.getSystemService(NotificationManager::class.java)
            // WHY lautlos (Nutzer-Wunsch): nie Ton, nie Vibration – egal wofür.  LOW = kein Ton,
            // Benachrichtigung erscheint trotzdem in der Liste.
            manager.deleteNotificationChannel(CHANNEL_EVENTS_OLD)
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_EVENTS,
                    context.getString(R.string.channel_events),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                },
            )
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_SERVICE,
                    context.getString(R.string.channel_service),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        }
    }
}
