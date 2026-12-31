// WHAT: Die eine Flutter-Engine des Prozesses und ihre Brücke.
// WHY: ein Objekt für alle Einstiege (Fenster, Dienst, Hintergrund-Abruf, Start nach Boot): wer zuerst kommt, startet Dart; alle anderen benutzen dieselbe Instanz.
package com.martin27222.simpleshare

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

object EngineHolder {
    private var engine: FlutterEngine? = null
    private var bridge: Bridge? = null

    /** Nur vom Haupt-Thread aufrufen. */
    fun ensure(context: Context): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val created = FlutterEngine(app)
        // WHY vor dem Start von Dart: Dart ruft die Brücke schon in `main`.
        bridge = Bridge(app, created.dartExecutor.binaryMessenger)
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = created
        return created
    }

    fun bridge(context: Context): Bridge {
        ensure(context)
        return bridge ?: error("Brücke fehlt trotz gestarteter Engine")
    }
}
