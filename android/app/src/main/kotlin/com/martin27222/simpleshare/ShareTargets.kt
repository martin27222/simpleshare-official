// WHAT: Geräte als Ziele im Teilen-Dialog des Systems (PLAN D34, R14).
// WHY: jedes Gerät direkt im Teilen-Dialog spart den Umweg über die App; die Liste kommt aus Dart.
package com.martin27222.simpleshare

import android.app.Person
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon

// Muss zu `res/xml/share_targets.xml` passen.
private const val CATEGORY_DEVICE = "com.martin27222.simpleshare.category.DEVICE"

object ShareTargets {
    /** Ersetzt alle Ziele.  Mehr als das System erlaubt, lässt es nicht zu → Rest entfällt. */
    fun set(context: Context, targets: List<Map<String, String>>) {
        val manager = context.getSystemService(ShortcutManager::class.java)
        val open = Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        manager.dynamicShortcuts = targets.take(manager.maxShortcutCountPerActivity).map { target ->
            val name = target.getValue("name")
            ShortcutInfo.Builder(context, target.getValue("id"))
                .setShortLabel(name)
                .setLongLived(true)
                .setCategories(setOf(CATEGORY_DEVICE))
                .setPerson(Person.Builder().setName(name).build())
                .setIcon(Icon.createWithResource(context, R.drawable.ic_device))
                .setIntent(open)
                .build()
        }
    }
}
