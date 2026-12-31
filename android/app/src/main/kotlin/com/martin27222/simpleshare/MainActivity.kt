// WHAT: Das eine Fenster der App.  Reicht Absichten des Systems (Teilen, Kachel, Benachrichtigung) an die Brücke weiter – sonst nichts.
// WHY: singleTask + gemeinsame Engine: App, Hintergrunddienst und Hintergrund-Abruf teilen sich EINE Flutter-Engine, also genau einen Sync (PLAN §4).  Eine zweite Activity würde sie ihr wegnehmen.
package com.martin27222.simpleshare

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val bridge: Bridge get() = EngineHolder.bridge(this)

    override fun provideFlutterEngine(context: Context): FlutterEngine = EngineHolder.ensure(context)

    // WHY: die Engine gehört dem Prozess, nicht dem Fenster (der Dienst braucht sie weiter).
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        bridge.attach(this)
        // WHY nur beim ersten Start: nach Drehen oder Wiederherstellen liefert Android dieselbe
        // Absicht erneut – das Geteilte würde ein zweites Mal gesendet.
        val replayed = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !replayed) {
            bridge.handleIntent(intent)
        }
    }

    override fun onResume() {
        super.onResume()
        bridge.onResume()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        bridge.handleIntent(intent)
    }

    override fun onDestroy() {
        bridge.detach(this)
        super.onDestroy()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            bridge.onFocus()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bridge.onPermissionResult(
            requestCode,
            grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED },
        )
    }

    @Deprecated("Android bietet für Ergebnisse ohne androidx keinen anderen Weg")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        bridge.onActivityResult(requestCode, resultCode, data)
    }
}
