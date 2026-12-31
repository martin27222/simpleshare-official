// WHAT: Kachel „Zwischenablage senden" in den Schnelleinstellungen (PLAN D28).
// WHY: öffnet die App: Android gibt die Zwischenablage nur an ein Fenster mit Fokus; gelesen und gesendet wird danach in Dart – derselbe Weg wie beim Knopf in der App.
package com.martin27222.simpleshare

import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.service.quicksettings.TileService

class ClipboardTileService : TileService() {
    override fun onClick() {
        val open = Intent(this, MainActivity::class.java)
            .setAction(ACTION_SEND_CLIPBOARD)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(
                PendingIntent.getActivity(
                    this,
                    0,
                    open,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                ),
            )
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated")
            startActivityAndCollapse(open)
        }
    }
}
